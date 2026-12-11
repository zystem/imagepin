import std/[os, strutils, times, uri]
import promlite
import kubeclient
import imagepin/[httpx, kube, pinner, imageref, log, pullsecret]

proc envInt(name: string; default: int): int =
  let v = getEnv(name, $default)
  try:
    parseInt(v)
  except ValueError:
    stderr.writeLine(name & " must be a whole number, got '" & v & "'")
    quit(2)

proc envBool(name: string): bool =
  getEnv(name, "").toLowerAscii in ["1", "true", "yes"]

proc csv(name: string): seq[string] =
  for p in getEnv(name, "").split(','):
    if p.strip().len > 0:
      result.add p.strip()

proc hostOf(url: string): string =
  let u = parseUri(url)
  if u.port.len > 0: u.hostname & ":" & u.port else: u.hostname

var
  cfg: Config
  state: PinnerState
  kubeApi: Client
  harborReq: Requester
  dockerConfigPath: string  ## no login was set: it is read from this file (the mounted pull secret)
  pullAuth: PullAuth        ## what was found in the last cycle

proc refreshPullAuth() =
  ## Once per cycle, so that a rotated secret is used. A failure keeps the login
  ## that was found before; the log says when the state changes, never the value.
  let found = readPullAuth(dockerConfigPath, cfg.harborHosts)
  if found.header.len > 0:
    if pullAuth.header.len == 0:
      logInfo("Harbor login is from the pull secret in " & dockerConfigPath)
    pullAuth = found
  elif found.error != pullAuth.error:
    if pullAuth.header.len > 0:
      logError("pull secret not read, the earlier login is kept: " & found.error)
    else:
      logError("no Harbor login: " & found.error & ". Harbor is called without one.")
    pullAuth.error = found.error

proc collect(m: var MetricsBuilder) {.gcsafe.} =
  {.cast(gcsafe).}:
    let started = epochTime()
    if dockerConfigPath.len > 0:
      refreshPullAuth()
    logInfo("cycle start")
    var stats = runCycle(cfg, kubeApi, harborReq, state, started)
    finishCycle(state, stats, epochTime())
    logInfo("cycle done: in use=" & $stats.imagesInUse & " pinned=" & $stats.pinned &
      " created=" & $stats.created & " missing=" & $stats.missing.len &
      " failed=" & $stats.failed & " stale=" & $stats.stalePins &
      " removed=" & $stats.removed & " in " & $state.last.durationSeconds & "s")
    emitMetrics(m, cfg, state)

proc main() =
  cfg.cluster = getEnv("CLUSTER_NAME")
  if not isValidClusterName(cfg.cluster):
    stderr.writeLine("CLUSTER_NAME is required: lower case letters, digits, '.' and '-', " &
      "40 characters at most")
    quit(2)
  cfg.harborApi = getEnv("HARBOR_API_URL").strip(chars = {'/'})
  if cfg.harborApi.len == 0:
    stderr.writeLine("HARBOR_API_URL env variable is required.")
    quit(2)
  if not cfg.harborApi.endsWith("/api/v2.0"):
    logError("HARBOR_API_URL is '" & cfg.harborApi & "': the API of Harbor is at /api/v2.0, " &
      "and any other address answers with the web page (nothing can be pinned). Is it meant?")
  cfg.pinTag = getEnv("PIN_TAG")
  if cfg.pinTag.len == 0:
    cfg.pinTag = pinTagName(cfg.cluster)
  elif not isValidTagName(cfg.pinTag):
    stderr.writeLine("PIN_TAG is not a valid tag: 1 to 128 characters, letters, digits, '_', '.', '-'; " &
      "not '.' or '-' first")
    quit(2)
  cfg.harborHosts = csv("HARBOR_REGISTRY_HOSTS")
  if cfg.harborHosts.len == 0:
    cfg.harborHosts = @[hostOf(cfg.harborApi)]
  try:
    cfg.sources = parseSources(getEnv("SOURCES", "all"))
  except ValueError as e:
    stderr.writeLine("SOURCES: " & e.msg)
    quit(2)
  cfg.dryRun = envBool("DRY_RUN")
  cfg.unpinAfterSeconds = envInt("UNPIN_AFTER_SECONDS", 0)
  cfg.sweepIntervalSeconds = envInt("SWEEP_INTERVAL_SECONDS", 3600)
  cfg.sweepProjects = csv("SWEEP_PROJECTS")

  let timeoutMs = envInt("HTTP_TIMEOUT_SECONDS", 30) * 1000
  let devUrl = getEnv("KUBE_API_URL").strip(chars = {'/'})
  try:
    var kcfg: ClusterConfig
    if devUrl.len > 0:   # development: kubectl proxy or a fake server
      kcfg = devConfig(devUrl, getEnv("KUBE_TOKEN_FILE"))
      kcfg.caFile = getEnv("KUBE_CA_FILE")
    else:
      kcfg = inClusterConfig()
      kcfg.tokenFile = getEnv("KUBE_TOKEN_FILE", kcfg.tokenFile)
      kcfg.caFile = getEnv("KUBE_CA_FILE", kcfg.caFile)
    kcfg.timeoutMs = timeoutMs
    kubeApi = newClient(kcfg)
    if getEnv("HARBOR_USERNAME").len > 0 or getEnv("HARBOR_PASSWORD").len > 0:
      harborReq = newHarborRequester(getEnv("HARBOR_USERNAME"), getEnv("HARBOR_PASSWORD"),
        getEnv("HARBOR_CA_FILE"), timeoutMs)
    else:
      dockerConfigPath = getEnv("HARBOR_DOCKERCONFIG")
      if dockerConfigPath.len == 0:
        logError("no Harbor login: neither HARBOR_USERNAME and HARBOR_PASSWORD nor HARBOR_DOCKERCONFIG " &
          "is set (Helm: harbor.pullSecret, harbor.existingSecret, or harbor.username and harbor.password). " &
          "Harbor is called without one: private projects answer 401, and no tag can be written.")
      harborReq = newHarborRequester(
        proc(): string {.gcsafe.} = {.cast(gcsafe).}: pullAuth.header,
        getEnv("HARBOR_CA_FILE"), timeoutMs)
  except KubeError as e:
    stderr.writeLine(e.msg & ". imagepin runs inside a cluster.")
    quit(2)
  except CatchableError as e:
    stderr.writeLine("cannot set up TLS (check KUBE_CA_FILE and HARBOR_CA_FILE): " & e.msg)
    quit(2)

  let exporterPort = envInt("EXPORTER_PORT", 9090)
  let bindAddress = getEnv("BIND_ADDRESS", "0.0.0.0")
  logInfo("cluster=" & cfg.cluster & " harbor=" & cfg.harborApi & " hosts=" &
    cfg.harborHosts.join(",") & " dry_run=" & $cfg.dryRun & " unpin_after=" &
    $cfg.unpinAfterSeconds & "s")
  let exporter = newExporter(
    address = bindAddress,
    port = exporterPort,
    refreshIntervalSeconds = envInt("REFRESH_INTERVAL_SECONDS", 300),
    collector = collect,
    dataDir = getEnv("PROM_LITE_DATA_DIR", "/data"),
    metricsFileName = "metrics")
  exporter.run()

when isMainModule:
  main()
