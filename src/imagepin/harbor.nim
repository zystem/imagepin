## The part of the Harbor API v2.0 that is used.

import std/[httpclient, strutils, uri]
import yyjson
import ./httpx

type
  ArtifactInfo* = object
    found*: bool           ## false on 404
    digest*: string
    pushTime*: string      ## ISO 8601 in UTC: it sorts as text
    tags*: seq[string]

  HarborError* = object of CatchableError

proc readHarborJson(resp: HttpResult; api, what: string): JsonDoc =
  ## An answer of 200 that is not JSON is almost always the web page of Harbor:
  ## the URL lacks /api/v2.0. Say so, once, instead of a parser message.
  let text = resp.body.strip(trailing = false)
  if text.len == 0 or text[0] notin {'{', '['}:
    var start = text[0 ..< min(text.len, 24)].replace("\n", " ")
    raise newException(HarborError, what & ": Harbor answered HTTP " & $resp.code &
      " with something that is not JSON (it starts with '" & start & "'): check " &
      "HARBOR_API_URL, it must end with /api/v2.0 (now: " & api & ")")
  try:
    result = readJson(resp.body)
  except JsonReadError as e:
    # found by the fuzz target: a body that starts with { or [ but is cut or broken
    raise newException(HarborError, what & ": Harbor answered HTTP " & $resp.code &
      " with JSON that cannot be read (" & e.msg & ")")

proc repoUrl(api, project, repo: string): string =
  # The slashes of a repository name are encoded twice in the Harbor API.
  api & "/projects/" & encodeUrl(project) & "/repositories/" &
    encodeUrl(encodeUrl(repo))

proc getArtifact*(req: Requester; api, project, repo, reference: string): ArtifactInfo =
  ## `reference` is a tag or a digest.
  let resp = req(HttpGet, repoUrl(api, project, repo) & "/artifacts/" &
    encodeUrl(reference) & "?with_tag=true", "")
  if resp.code == 404:
    return
  if resp.code != 200:
    raise newException(HarborError, "GET artifact " & project & "/" & repo & ":" &
      reference & ": HTTP " & $resp.code)
  var doc = readHarborJson(resp, api, "GET artifact " & project & "/" & repo & ":" & reference)
  defer: doc.close()
  let root = doc.root()
  result.found = true
  result.digest = root.getStr("digest")
  result.pushTime = root.getStr("push_time")
  let tags = root["tags"]
  if tags.isArray:
    for t in tags.items:
      result.tags.add t.getStr("name")

proc addTag*(req: Requester; api, project, repo, digest, tag: string) =
  let resp = req(HttpPost, repoUrl(api, project, repo) & "/artifacts/" &
    encodeUrl(digest) & "/tags", "{\"name\":\"" & tag & "\"}")
  if resp.code in [200, 201]:
    return
  if resp.code == 409:
    # Harbor 2.15 answers 409 when the tag exists in the repository, on this artifact or on another
    # (it never moves a tag). On this one it is what we wanted: another writer, or an earlier
    # attempt whose answer was lost, was first. On another one it is a real conflict.
    let now = getArtifact(req, api, project, repo, digest)
    if now.found and tag in now.tags:
      return
    raise newException(HarborError, "add tag " & tag & " to " & project & "/" & repo &
      "@" & digest & ": HTTP 409, the tag is on another artifact of the repository")
  raise newException(HarborError, "add tag " & tag & " to " & project & "/" & repo &
    "@" & digest & ": HTTP " & $resp.code)

proc deleteTag*(req: Requester; api, project, repo, digest, tag: string) =
  let resp = req(HttpDelete, repoUrl(api, project, repo) & "/artifacts/" &
    encodeUrl(digest) & "/tags/" & encodeUrl(tag), "")
  if resp.code notin [200, 204, 404]:
    raise newException(HarborError, "delete tag " & tag & " from " & project & "/" &
      repo & "@" & digest & ": HTTP " & $resp.code)

type
  PinnedTag* = object
    project*, repo*, digest*, tag*: string

proc listProjects*(req: Requester; api: string): seq[string] =
  var page = 1
  while true:
    let resp = req(HttpGet, api & "/projects?page=" & $page & "&page_size=100", "")
    if resp.code != 200:
      raise newException(HarborError, "list projects: HTTP " & $resp.code)
    var doc = readHarborJson(resp, api, "list projects")
    defer: doc.close()
    let root = doc.root()
    if not root.isArray:
      raise newException(HarborError, "list projects: not an array")
    for p in root.items:
      result.add p.getStr("name")
    if root.len < 100:
      return
    inc page

proc listRepositories*(req: Requester; api, project: string): seq[string] =
  ## Names without the project part.
  var page = 1
  while true:
    let resp = req(HttpGet, api & "/projects/" & encodeUrl(project) &
      "/repositories?page=" & $page & "&page_size=100", "")
    if resp.code != 200:
      raise newException(HarborError, "list repositories of " & project & ": HTTP " &
        $resp.code)
    var doc = readHarborJson(resp, api, "list repositories of " & project)
    defer: doc.close()
    let root = doc.root()
    if not root.isArray:
      raise newException(HarborError, "list repositories: not an array")
    for r in root.items:
      let full = r.getStr("name")
      let slash = full.find('/')
      if slash >= 0:
        result.add full[slash + 1 .. ^1]
    if root.len < 100:
      return
    inc page

proc listPinnedTags*(req: Requester; api, project, repo, tag: string): seq[PinnedTag] =
  ## The artifacts of one repository that carry the tag `tag` (the filter of
  ## Harbor matches by prefix, so the name is compared again here).
  var page = 1
  while true:
    let resp = req(HttpGet, repoUrl(api, project, repo) & "/artifacts?page=" & $page &
      "&page_size=100&with_tag=true&q=" & encodeUrl("tags=~" & tag), "")
    if resp.code != 200:
      raise newException(HarborError, "list artifacts of " & project & "/" & repo &
        ": HTTP " & $resp.code)
    var doc = readHarborJson(resp, api, "list artifacts of " & project & "/" & repo)
    defer: doc.close()
    let root = doc.root()
    if not root.isArray:
      raise newException(HarborError, "list artifacts: not an array")
    for a in root.items:
      let tags = a["tags"]
      if not tags.isArray:
        continue
      for t in tags.items:
        let name = t.getStr("name")
        if name == tag:
          result.add PinnedTag(project: project, repo: repo,
            digest: a.getStr("digest"), tag: name)
    if root.len < 100:
      return
    inc page
