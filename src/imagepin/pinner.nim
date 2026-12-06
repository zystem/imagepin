## One cycle: read the images of the cluster, pin them in Harbor, and now and
## then remove the pins of images that the cluster no longer uses.

import std/[strutils, tables, sets, algorithm]
import promlite
import ./[httpx, imageref, kube, harbor, log]

type
  Config* = object
    cluster*: string
    kubeApi*: string             ## https://10.96.0.1:443
    harborApi*: string           ## https://harbor.example/api/v2.0
    harborHosts*: seq[string]    ## registry hosts that are this Harbor
    sources*: seq[Source]
    dryRun*: bool
    unpinAfterSeconds*: int      ## 0: a pin is never removed
    sweepIntervalSeconds*: int
    sweepProjects*: seq[string]  ## projects to look at for stale pins, besides
                                 ## those whose images run now

  Missing* = object
    project*, repo*, reference*: string

  CycleStats* = object
    sources*: seq[SourceResult]
    pods*: int
    imagesInUse*: int        ## distinct references, any registry
    foreign*: int            ## of another registry
    unparseable*: int
    pinned*: int             ## pinned after this cycle (already or new)
    created*: int
    wouldCreate*: int
    missing*: seq[Missing]
    failed*: int
    sweepRan*: bool
    sweepErrors*: int
    stalePins*: int
    removed*: int
    wouldRemove*: int
    startedAt*, durationSeconds*: float

  PinnerState* = object
    ## When a pin was last wanted, by "project/repo:tag". In memory only: after
    ## a restart every pin that is not wanted starts its grace time again.
    lastWanted*: Table[string, float]
    lastSweep*: float
    createdTotal*, removedTotal*: int64
    cycles*: int64
    last*: CycleStats
    lastSuccess*: float

proc pinKey(project, repo, tag: string): string =
  project & "/" & repo & ":" & tag

proc incompleteSources(s: CycleStats): bool =
  for r in s.sources:
    if not r.ok:
      return true

proc sweep(cfg: Config; harborReq: Requester; state: var PinnerState; now: float;
    wantedKeys: HashSet[string]; projects: HashSet[string]; stats: var CycleStats) =
  let prefix = pinTagPrefix(cfg.cluster)
  var seen = initHashSet[string]()
  var projectList: seq[string]
  for p in projects:
    projectList.add p
  projectList.sort()
  stats.sweepRan = true
  for project in projectList:
    var repos: seq[string]
    try:
      repos = listRepositories(harborReq, cfg.harborApi, project)
    except CatchableError as e:
      logError("sweep: " & e.msg)
      inc stats.sweepErrors
      continue
    for repo in repos:
      var pins: seq[PinnedTag]
      try:
        pins = listPinnedTags(harborReq, cfg.harborApi, project, repo, prefix)
      except CatchableError as e:
        logError("sweep: " & e.msg)
        inc stats.sweepErrors
        continue
      for pin in pins:
        let key = pinKey(pin.project, pin.repo, pin.tag)
        seen.incl key
        if key in wantedKeys:
          continue
        inc stats.stalePins
        if key notin state.lastWanted:
          state.lastWanted[key] = now      # first time that we see it: start the grace time
          continue
        if now - state.lastWanted[key] < float(cfg.unpinAfterSeconds):
          continue
        if cfg.dryRun:
          inc stats.wouldRemove
          logInfo("dry run: would remove tag " & pin.tag & " from " & pin.project & "/" &
            pin.repo & "@" & pin.digest)
          continue
        try:
          deleteTag(harborReq, cfg.harborApi, pin.project, pin.repo, pin.digest, pin.tag)
          inc stats.removed
          inc state.removedTotal
          logInfo("removed tag " & pin.tag & " from " & pin.project & "/" & pin.repo &
            "@" & pin.digest & ": not used by the cluster for " &
            $int(now - state.lastWanted[key]) & "s")
          state.lastWanted.del key
        except CatchableError as e:
          logError(e.msg)
          inc stats.sweepErrors
  # forget what was not seen in the projects that were looked at
  var forget: seq[string]
  for key in state.lastWanted.keys:
    let project = key[0 ..< key.find('/')]
    if project in projects and key notin seen and key notin wantedKeys:
      forget.add key
  for key in forget:
    state.lastWanted.del key
  state.lastSweep = now

proc runCycle*(cfg: Config; kubeReq, harborReq: Requester; state: var PinnerState;
    now: float): CycleStats =
  result.startedAt = now
  # 1. the images of the cluster
  var uses: seq[ImageUse]
  for source in cfg.sources:
    let r = listSource(kubeReq, cfg.kubeApi, source, uses)
    result.sources.add r
    if r.source == sPods:
      result.pods = r.objects
    if not r.ok:
      logError("cannot list " & $source & ": " & r.error)

  # 2. distinct references of this Harbor
  type Want = object
    project, repo, reference: string   # reference: a digest, or a tag
    byDigest: bool
  var wants: seq[Want]
  var seenWants = initHashSet[string]()
  var allRefs = initHashSet[string]()
  var foreignRefs = initHashSet[string]()
  for u in uses:
    var r: ImageRef
    try:
      r = parseImageRef(u.image)
    except ValueError as e:
      inc result.unparseable
      logError(u.where & ": " & e.msg)
      continue
    var digest = r.digest
    if digest.len == 0:
      digest = digestFromImageId(u.imageId)
    let reference =
      if digest.len > 0: digest
      elif r.tag.len > 0: r.tag
      else: "latest"
    allRefs.incl r.registry & "/" & r.path & "|" & reference
    if r.registry notin cfg.harborHosts:
      foreignRefs.incl r.registry & "/" & r.path & "|" & reference
      continue
    if r.project.len == 0 or r.repository.len == 0:
      inc result.unparseable
      logError(u.where & ": '" & u.image & "' has no project in its name")
      continue
    let key = r.project & "/" & r.repository & "|" & reference
    if key in seenWants:
      continue
    seenWants.incl key
    wants.add Want(project: r.project, repo: r.repository, reference: reference,
      byDigest: digest.len > 0)
  result.imagesInUse = allRefs.len
  result.foreign = foreignRefs.len

  # 3. pin
  var wantedKeys = initHashSet[string]()
  var projects = initHashSet[string]()
  var done = initHashSet[string]()      # project/repo@digest handled
  for w in wants:
    projects.incl w.project
    try:
      let info = getArtifact(harborReq, cfg.harborApi, w.project, w.repo, w.reference)
      if not info.found:
        result.missing.add Missing(project: w.project, repo: w.repo, reference: w.reference)
        logError("not in Harbor: " & w.project & "/" & w.repo & " " & w.reference)
        continue
      let digest = if w.byDigest: w.reference else: info.digest
      let doneKey = w.project & "/" & w.repo & "@" & digest
      if doneKey in done:
        continue
      done.incl doneKey
      let tag = pinTagName(cfg.cluster, digest)
      wantedKeys.incl pinKey(w.project, w.repo, tag)
      state.lastWanted[pinKey(w.project, w.repo, tag)] = now
      if tag in info.tags:
        inc result.pinned
        continue
      if cfg.dryRun:
        inc result.wouldCreate
        logInfo("dry run: would add tag " & tag & " to " & w.project & "/" & w.repo &
          "@" & digest)
        continue
      addTag(harborReq, cfg.harborApi, w.project, w.repo, digest, tag)
      inc result.created
      inc state.createdTotal
      inc result.pinned
      logInfo("added tag " & tag & " to " & w.project & "/" & w.repo & "@" & digest)
    except CatchableError as e:
      inc result.failed
      logError(w.project & "/" & w.repo & " " & w.reference & ": " & e.msg)

  # 4. remove the pins of images that left the cluster
  for p in cfg.sweepProjects:
    projects.incl p
  for key in state.lastWanted.keys:
    projects.incl key[0 ..< key.find('/')]
  let due = now - state.lastSweep >= float(cfg.sweepIntervalSeconds)
  if cfg.unpinAfterSeconds > 0 and due:
    # What is not in the lists must never be taken for "not used": a sweep after
    # an incomplete read, or with no Pod at all, or with a failed lookup, would
    # remove pins of images that run.
    if result.incompleteSources() or result.pods == 0 or result.failed > 0:
      logInfo("sweep skipped: the picture of the cluster is not complete")
    else:
      sweep(cfg, harborReq, state, now, wantedKeys, projects, result)

proc finishCycle*(state: var PinnerState; stats: CycleStats; endedAt: float) =
  inc state.cycles
  state.last = stats
  state.last.durationSeconds = endedAt - stats.startedAt
  if not stats.incompleteSources() and stats.failed == 0:
    state.lastSuccess = endedAt

proc emitMetrics*(m: var MetricsBuilder; cfg: Config; state: PinnerState) =
  let s = state.last
  template g(name, helpText: string; value: SomeNumber; lbls: openArray[Label] = []) =
    m.help(name, helpText)
    m.gauge(name, value, labels = lbls)
  g("imagepin_info", "Static facts about this pinner", 1,
    {"cluster": cfg.cluster, "dry_run": $cfg.dryRun})
  g("imagepin_cycles_total", "Cycles run since the start", state.cycles)
  g("imagepin_last_success_timestamp_seconds",
    "End of the last cycle that read the whole cluster and had no failed image; 0 if none",
    state.lastSuccess)
  g("imagepin_cycle_duration_seconds", "Duration of the last cycle", s.durationSeconds)
  g("imagepin_images_in_use", "Distinct image references used in the cluster, any registry",
    s.imagesInUse)
  g("imagepin_images_foreign", "Image references of other registries, not pinned", s.foreign)
  g("imagepin_images_unparseable", "Image references that could not be used", s.unparseable)
  g("imagepin_images_pinned", "Images of this Harbor that carry a pin after the last cycle",
    s.pinned)
  g("imagepin_images_missing",
    "Images in use that Harbor does not have: retention was too quick, or they were never pushed",
    s.missing.len)
  g("imagepin_images_failed", "Images that could not be pinned in the last cycle", s.failed)
  g("imagepin_pins_would_create", "Pins that a dry run would create", s.wouldCreate)
  g("imagepin_pins_stale", "Pins in Harbor that no image in the cluster needs (last sweep)",
    s.stalePins)
  g("imagepin_pins_would_remove", "Pins that a dry run would remove", s.wouldRemove)
  g("imagepin_sweep_errors", "Errors in the last sweep", s.sweepErrors)
  g("imagepin_sweep_last_timestamp_seconds", "Start of the last sweep; 0 if none",
    state.lastSweep)
  g("imagepin_dry_run", "1 when nothing is written to Harbor", if cfg.dryRun: 1 else: 0)
  m.help("imagepin_pins_created_total", "Pins created since the start")
  m.counter("imagepin_pins_created_total", state.createdTotal)
  m.help("imagepin_pins_removed_total", "Pins removed since the start")
  m.counter("imagepin_pins_removed_total", state.removedTotal)
  m.help("imagepin_source_up", "1 when the list of this kind of object was read completely")
  m.help("imagepin_source_objects", "Objects of this kind that were read")
  for r in s.sources:
    m.gauge("imagepin_source_up", if r.ok: 1 else: 0, labels = {"kind": $r.source})
    m.gauge("imagepin_source_objects", r.objects, labels = {"kind": $r.source})
  m.help("imagepin_image_missing", "An image in use that Harbor does not have")
  for x in s.missing:
    m.gauge("imagepin_image_missing", 1, labels = {"project": x.project,
      "repository": x.repo, "reference": x.reference})
