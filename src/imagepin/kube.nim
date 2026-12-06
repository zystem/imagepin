## Reads the images that the cluster uses: from the Pods, and from the
## templates of the workloads, because a CronJob has no Pod between two runs
## and a Deployment scaled to zero has none at all.

import std/[httpclient, strutils, uri, tables]
import yyjson
import ./httpx

type
  Source* = enum
    sPods = "pods"
    sDeployments = "deployments"
    sStatefulSets = "statefulsets"
    sDaemonSets = "daemonsets"
    sReplicaSets = "replicasets"
    sJobs = "jobs"
    sCronJobs = "cronjobs"

  ImageUse* = object
    image*: string       ## the reference as written in the spec
    imageId*: string     ## `imageID` of the container status, only for Pods
    source*: Source
    where*: string       ## namespace/name, for the log

  SourceResult* = object
    source*: Source
    ok*: bool
    objects*: int
    error*: string

const
  PageSize = 200
  ## the path of the list, and the JSON path of the Pod spec inside an object
  sourcePath*: array[Source, string] = [
    sPods: "/api/v1/pods",
    sDeployments: "/apis/apps/v1/deployments",
    sStatefulSets: "/apis/apps/v1/statefulsets",
    sDaemonSets: "/apis/apps/v1/daemonsets",
    sReplicaSets: "/apis/apps/v1/replicasets",
    sJobs: "/apis/batch/v1/jobs",
    sCronJobs: "/apis/batch/v1/cronjobs"]

proc parseSources*(csv: string): seq[Source] =
  ## "all" or a comma list of the names above. Raises ValueError.
  if csv.strip() in ["", "all"]:
    for s in Source:
      result.add s
    return
  for part in csv.split(','):
    let name = part.strip()
    var found = false
    for s in Source:
      if $s == name:
        result.add s
        found = true
    if not found:
      raise newException(ValueError, "unknown source '" & name & "'")

proc podSpecOf(obj: JsonVal; source: Source): JsonVal =
  case source
  of sPods: obj["spec"]
  of sCronJobs: obj["spec"]["jobTemplate"]["spec"]["template"]["spec"]
  else: obj["spec"]["template"]["spec"]

proc addContainers(spec: JsonVal; field: string; statuses: Table[string, string];
    source: Source; where: string; uses: var seq[ImageUse]) =
  let list = spec[field]
  if not list.isArray:
    return
  for c in list.items:
    let image = c.getStr("image")
    if image.len == 0:
      continue
    uses.add ImageUse(image: image, imageId: statuses.getOrDefault(c.getStr("name")),
      source: source, where: where)

proc statusImageIds(obj: JsonVal): Table[string, string] =
  for field in ["containerStatuses", "initContainerStatuses",
      "ephemeralContainerStatuses"]:
    let list = obj["status"][field]
    if not list.isArray:
      continue
    for cs in list.items:
      result[cs.getStr("name")] = cs.getStr("imageID")

proc imagesOfObject*(obj: JsonVal; source: Source): seq[ImageUse] =
  let where = obj["metadata"].getStr("namespace") & "/" & obj["metadata"].getStr("name")
  let spec = podSpecOf(obj, source)
  if not spec.isObject:
    return
  let ids = if source == sPods: statusImageIds(obj) else: initTable[string, string]()
  for field in ["containers", "initContainers", "ephemeralContainers"]:
    addContainers(spec, field, ids, source, where, result)

proc listSource*(get: Requester; apiBase: string; source: Source;
    uses: var seq[ImageUse]): SourceResult =
  ## Reads every page of the list. On an error `uses` keeps what was read
  ## before it: the caller must not trust it as complete (`ok` is false).
  result.source = source
  var cont = ""
  while true:
    var url = apiBase & sourcePath[source] & "?limit=" & $PageSize
    if cont.len > 0:
      url &= "&continue=" & encodeUrl(cont)
    var resp: HttpResult
    try:
      resp = get(HttpGet, url, "")
    except CatchableError as e:
      result.error = e.msg
      return
    if resp.code != 200:
      result.error = "HTTP " & $resp.code & " for " & sourcePath[source]
      return
    try:
      var doc = readJson(resp.body)
      defer: doc.close()
      let root = doc.root()
      let items = root["items"]
      if items.isArray:
        for obj in items.items:
          inc result.objects
          uses.add imagesOfObject(obj, source)
      cont = root["metadata"].getStr("continue")
    except CatchableError as e:
      result.error = "bad JSON from " & sourcePath[source] & ": " & e.msg
      return
    if cont.len == 0:
      result.ok = true
      return
