import unittest2
import std/[httpclient, strutils]
import ../src/imagepin/[harbor, httpx]
import fakes

suite "harbor":
  test "a repository name with a slash is encoded twice":
    var seen: seq[string]
    let req: Requester = proc(meth: HttpMethod; url, body: string): HttpResult {.gcsafe.} =
      {.cast(gcsafe).}:
        seen.add $meth & " " & url
      HttpResult(code: 404, body: "{}")
    let info = getArtifact(req, HarborApi, "team", "app/web", "v1")
    check not info.found
    check seen == @["GET " & HarborApi &
      "/projects/team/repositories/app%252Fweb/artifacts/v1?with_tag=true"]

  test "an artifact with its tags":
    let h = newFakeHarbor()
    h.add("team", "app/web", digestOf(1), @["v1", "imagepin-c-000000000001"])
    let info = getArtifact(h.requester(), HarborApi, "team", "app/web", "v1")
    check info.found
    check info.digest == digestOf(1)
    check info.tags == @["v1", "imagepin-c-000000000001"]

  test "an error other than 404 raises":
    let req: Requester = proc(meth: HttpMethod; url, body: string): HttpResult {.gcsafe.} =
      HttpResult(code: 500, body: "")
    expect HarborError: discard getArtifact(req, HarborApi, "p", "r", "v")
    expect HarborError: addTag(req, HarborApi, "p", "r", digestOf(1), "t")
    expect HarborError: deleteTag(req, HarborApi, "p", "r", digestOf(1), "t")

  test "add and delete a tag":
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1))
    addTag(h.requester(), HarborApi, "team", "app", digestOf(1), "imagepin-c-x")
    check h.tagsOf("team", "app", digestOf(1)) == @["imagepin-c-x"]
    check h.writes[0].startsWith("POST team/app " & digestOf(1))
    check """{"name":"imagepin-c-x"}""" in h.writes[0]
    deleteTag(h.requester(), HarborApi, "team", "app", digestOf(1), "imagepin-c-x")
    check h.tagsOf("team", "app", digestOf(1)).len == 0

  test "pinned tags of one repository, by prefix":
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["v1", "imagepin-a-000000000001"])
    h.add("team", "app", digestOf(2), @["imagepin-b-000000000002"])
    h.add("team", "app", digestOf(3), @["v3"])
    let pins = listPinnedTags(h.requester(), HarborApi, "team", "app", "imagepin-a-")
    check pins.len == 1
    check pins[0].tag == "imagepin-a-000000000001"
    check pins[0].digest == digestOf(1)

  test "projects and repositories":
    let h = newFakeHarbor()
    h.add("team", "app/web", digestOf(1))
    h.add("other", "x", digestOf(2))
    check listProjects(h.requester(), HarborApi).len == 2
    check listRepositories(h.requester(), HarborApi, "team") == @["app/web"]
