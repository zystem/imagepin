## The part of the Harbor API v2.0 that is used.

import std/[httpclient, strutils, uri]
import yyjson
import ./httpx

type
  ArtifactInfo* = object
    found*: bool           ## false on 404
    digest*: string
    tags*: seq[string]

  HarborError* = object of CatchableError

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
  var doc = readJson(resp.body)
  defer: doc.close()
  let root = doc.root()
  result.found = true
  result.digest = root.getStr("digest")
  let tags = root["tags"]
  if tags.isArray:
    for t in tags.items:
      result.tags.add t.getStr("name")

proc addTag*(req: Requester; api, project, repo, digest, tag: string) =
  let resp = req(HttpPost, repoUrl(api, project, repo) & "/artifacts/" &
    encodeUrl(digest) & "/tags", "{\"name\":\"" & tag & "\"}")
  if resp.code notin [200, 201]:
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
    var doc = readJson(resp.body)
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
    var doc = readJson(resp.body)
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

proc listPinnedTags*(req: Requester; api, project, repo, prefix: string): seq[PinnedTag] =
  ## The tags that start with `prefix`, in one repository.
  var page = 1
  while true:
    let resp = req(HttpGet, repoUrl(api, project, repo) & "/artifacts?page=" & $page &
      "&page_size=100&with_tag=true&q=" & encodeUrl("tags=~" & prefix), "")
    if resp.code != 200:
      raise newException(HarborError, "list artifacts of " & project & "/" & repo &
        ": HTTP " & $resp.code)
    var doc = readJson(resp.body)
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
        if name.startsWith(prefix):
          result.add PinnedTag(project: project, repo: repo,
            digest: a.getStr("digest"), tag: name)
    if root.len < 100:
      return
    inc page
