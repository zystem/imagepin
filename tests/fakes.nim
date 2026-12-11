## Fake Kubernetes API server and Harbor, in memory, behind `Requester`.

import std/[httpclient, strutils, tables, uri, sequtils]
import ../src/imagepin/[httpx, kube]

# ---- Kubernetes ----

type
  FakeKube* = ref object
    pages*: Table[Source, seq[string]]   ## JSON of each page of the list
    failCode*: Table[Source, int]
    requests*: seq[string]

proc newFakeKube*(): FakeKube =
  FakeKube()

proc requester*(k: FakeKube): Requester =
  result = proc(meth: HttpMethod; url, body: string): HttpResult {.gcsafe.} =
    {.cast(gcsafe).}:
      k.requests.add url
      let path = url.split('?')[0].replace("https://kube.test", "")
      for source in Source:
        if sourcePath(source) != path:
          continue
        if source in k.failCode:
          return HttpResult(code: k.failCode[source], body: "{}")
        var page = 0
        if "continue=" in url:
          page = parseInt(decodeUrl(url.split("continue=")[1].split('&')[0]))
        let pages = k.pages.getOrDefault(source, @[])
        if page >= pages.len:
          return HttpResult(code: 200, body: """{"metadata":{},"items":[]}""")
        return HttpResult(code: 200, body: pages[page])
      HttpResult(code: 404, body: "{}")

proc listJson*(items: seq[string]; next = ""): string =
  """{"metadata":{"continue":"""" & next & """"},"items":[""" & items.join(",") & "]}"

proc podJson*(ns, name: string; images: seq[(string, string)]; init: seq[(string, string)] = @[]): string =
  ## images: (spec image, imageID)
  var specs, stats: seq[string]
  var i = 0
  for (img, id) in images:
    specs.add """{"name":"c""" & $i & """","image":"""" & img & """"}"""
    stats.add """{"name":"c""" & $i & """","image":"""" & img & """","imageID":"""" & id & """"}"""
    inc i
  var initSpecs, initStats: seq[string]
  for (img, id) in init:
    initSpecs.add """{"name":"i""" & $i & """","image":"""" & img & """"}"""
    initStats.add """{"name":"i""" & $i & """","imageID":"""" & id & """"}"""
    inc i
  """{"metadata":{"namespace":"""" & ns & """","name":"""" & name & """"},"spec":{"containers":[""" &
    specs.join(",") & """],"initContainers":[""" & initSpecs.join(",") &
    """]},"status":{"containerStatuses":[""" & stats.join(",") &
    """],"initContainerStatuses":[""" & initStats.join(",") & "]}}"

proc templateSpec(images: seq[string]): string =
  """{"containers":[""" & images.mapIt("""{"name":"c","image":"""" & it & """"}""").join(",") & "]}"

proc workloadJson*(ns, name: string; images: seq[string]): string =
  ## Deployment, StatefulSet, DaemonSet, ReplicaSet and Job
  """{"metadata":{"namespace":"""" & ns & """","name":"""" & name &
    """"},"spec":{"template":{"spec":""" & templateSpec(images) & "}}}"

proc replicaSetJson*(ns, name: string; replicas: int; images: seq[string]): string =
  """{"metadata":{"namespace":"""" & ns & """","name":"""" & name &
    """"},"spec":{"replicas":""" & $replicas & ""","template":{"spec":""" & templateSpec(images) & "}}}"

proc jobJson*(ns, name: string; images: seq[string]; completionTime = ""; failedAt = ""): string =
  ## completionTime: when the Job succeeded; failedAt: when it got the condition Failed; both empty: it has not ended
  var status = ""
  if completionTime.len > 0:
    status = ""","status":{"completionTime":"""" & completionTime & """"}"""
  elif failedAt.len > 0:
    status = ""","status":{"conditions":[{"type":"Failed","status":"True","lastTransitionTime":"""" & failedAt & """"}]}"""
  """{"metadata":{"namespace":"""" & ns & """","name":"""" & name &
    """"},"spec":{"template":{"spec":""" & templateSpec(images) & "}}" & status & "}"

proc cronJobJson*(ns, name: string; images: seq[string]; running = false): string =
  ## running: a Job of this CronJob is active now (`status.active`); else it has never run
  let status = if running: ""","status":{"active":[{"name":"""" & name & """-1"}]}""" else: ""
  """{"metadata":{"namespace":"""" & ns & """","name":"""" & name &
    """"},"spec":{"jobTemplate":{"spec":{"template":{"spec":""" &
    templateSpec(images) & "}}}}" & status & "}"

# ---- Harbor ----

type
  FakeArtifact* = object
    digest*: string
    tags*: seq[string]
    pushTime*: string       ## ISO 8601; it sorts as text

  FakeHarbor* = ref object
    repos*: Table[string, seq[FakeArtifact]]   ## "project/repo" -> artifacts
    writes*: seq[string]                       ## "POST ..." and "DELETE ..."
    failPost*: bool

const HarborApi* = "https://harbor.test/api/v2.0"

proc newFakeHarbor*(): FakeHarbor =
  FakeHarbor()

proc digestOf*(n: int): string =
  ## 64 hex characters that differ in the first 12 too, like real digests
  "sha256:" & toHex(n, 4).toLowerAscii().repeat(16)

proc add*(h: FakeHarbor; project, repo: string; digest: string; tags: seq[string] = @[];
    pushTime = "") =
  h.repos.mgetOrPut(project & "/" & repo, @[]).add FakeArtifact(digest: digest, tags: tags,
    pushTime: pushTime)

proc tagsOf*(h: FakeHarbor; project, repo, digest: string): seq[string] =
  for a in h.repos.getOrDefault(project & "/" & repo):
    if a.digest == digest:
      return a.tags

proc findIndex(h: FakeHarbor; key, reference: string): int =
  let list = h.repos.getOrDefault(key)
  for i, a in list:
    if a.digest == reference or reference in a.tags:
      return i
  -1

proc artifactJson(a: FakeArtifact): string =
  """{"digest":"""" & a.digest & """","push_time":"""" & a.pushTime & """","tags":[""" &
    a.tags.mapIt("""{"name":"""" & it & """"}""").join(",") & "]}"

proc requester*(h: FakeHarbor): Requester =
  result = proc(meth: HttpMethod; url, body: string): HttpResult {.gcsafe.} =
    {.cast(gcsafe).}:
      let rest = url.replace(HarborApi, "")
      let path = rest.split('?')[0]
      let query = if '?' in rest: rest.split('?', 1)[1] else: ""
      var seg = path.strip(chars = {'/'}).split('/').mapIt(decodeUrl(it))
      if seg == @["projects"]:
        var names: seq[string]
        for key in h.repos.keys:
          let p = key.split('/')[0]
          if p notin names:
            names.add p
        return HttpResult(code: 200, body: "[" & names.mapIt("""{"name":"""" & it & """"}""").join(",") & "]")
      if seg.len == 3 and seg[0] == "projects" and seg[2] == "repositories":
        var items: seq[string]
        for key in h.repos.keys:
          if key.startsWith(seg[1] & "/"):
            items.add """{"name":"""" & key & """"}"""
        return HttpResult(code: 200, body: "[" & items.join(",") & "]")
      if seg.len >= 5 and seg[0] == "projects" and seg[2] == "repositories":
        let key = seg[1] & "/" & decodeUrl(seg[3])   # twice encoded
        if seg.len == 5:                             # list artifacts
          let prefix = decodeUrl(query.split("q=")[1].split('&')[0]).replace("tags=~", "")
          var items: seq[string]
          for a in h.repos.getOrDefault(key):
            if a.tags.anyIt(it.startsWith(prefix)):
              items.add artifactJson(a)
          return HttpResult(code: 200, body: "[" & items.join(",") & "]")
        let idx = h.findIndex(key, seg[5])
        if seg.len == 6 and meth == HttpGet:
          if idx < 0:
            return HttpResult(code: 404, body: "{}")
          return HttpResult(code: 200, body: artifactJson(h.repos[key][idx]))
        if seg.len == 7 and meth == HttpPost and seg[6] == "tags":
          h.writes.add "POST " & key & " " & seg[5] & " " & body
          if h.failPost:
            return HttpResult(code: 500, body: "{}")
          if idx < 0:
            return HttpResult(code: 404, body: "{}")
          let tag = body.split('"')[3]
          for a in h.repos[key]:        # a tag name is unique in a repository; Harbor 2.15 answers 409
            if tag in a.tags:
              return HttpResult(code: 409, body: """{"errors":[{"code":"CONFLICT","message":"tag """ & tag &
                """ already exists under the repository 1"}]}""")
          h.repos[key][idx].tags.add tag
          return HttpResult(code: 201, body: "")
        if seg.len == 8 and meth == HttpDelete:
          h.writes.add "DELETE " & key & " " & seg[5] & " " & seg[7]
          if idx < 0:
            return HttpResult(code: 404, body: "{}")
          h.repos[key][idx].tags.keepItIf(it != seg[7])
          return HttpResult(code: 200, body: "")
      HttpResult(code: 400, body: "unexpected " & $meth & " " & url)
