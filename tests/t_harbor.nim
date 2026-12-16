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

  test "a tag that is already on the artifact is not an error (Harbor answers 409)":
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["imagepin-c-x"])
    addTag(h.requester(), HarborApi, "team", "app", digestOf(1), "imagepin-c-x")
    check h.tagsOf("team", "app", digestOf(1)) == @["imagepin-c-x"]
    check h.writes.len == 1                         # one POST, no other write

  test "a tag that is on another artifact of the repository is an error":
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["imagepin-c-x"])
    h.add("team", "app", digestOf(2))
    expect HarborError: addTag(h.requester(), HarborApi, "team", "app", digestOf(2), "imagepin-c-x")
    check h.tagsOf("team", "app", digestOf(2)).len == 0     # not moved

  test "the artifacts that carry the tag of one cluster, not those of a cluster with a longer name":
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["v1", "imagepin-a"])
    h.add("team", "app", digestOf(2), @["imagepin-a-b"])      # the cluster "a-b"
    h.add("team", "app", digestOf(3), @["v3"])
    let pins = listPinnedTags(h.requester(), HarborApi, "team", "app", "imagepin-a")
    check pins.len == 1
    check pins[0].tag == "imagepin-a"
    check pins[0].digest == digestOf(1)

  test "the push time of an artifact is read":
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["v1"], "2026-01-02T03:04:05.000Z")
    check getArtifact(h.requester(), HarborApi, "team", "app", "v1").pushTime == "2026-01-02T03:04:05.000Z"

  test "projects and repositories":
    let h = newFakeHarbor()
    h.add("team", "app/web", digestOf(1))
    h.add("other", "x", digestOf(2))
    check listProjects(h.requester(), HarborApi).len == 2
    check listRepositories(h.requester(), HarborApi, "team") == @["app/web"]

suite "an answer that is not JSON":
  const Page = "<!doctype html><html><head><title>Harbor</title></head></html>"
  let webPage: Requester = proc(meth: HttpMethod; url, body: string): HttpResult {.gcsafe.} =
    HttpResult(code: 200, body: Page)

  proc failure(p: proc()): string =
    try:
      p()
    except HarborError as e:
      return e.msg

  test "every read says what to check, not a parser message":
    for msg in [
        failure(proc() = discard getArtifact(webPage, "https://h.example", "team", "app", "v1")),
        failure(proc() = discard listProjects(webPage, "https://h.example")),
        failure(proc() = discard listRepositories(webPage, "https://h.example", "team")),
        failure(proc() = discard listPinnedTags(webPage, "https://h.example", "team", "app", "t"))]:
      check "HARBOR_API_URL" in msg
      check "/api/v2.0" in msg
      check "https://h.example" in msg
      check "yyjson" notin msg
      check "<!doctype html>" in msg      # what it starts with, cut short
      check "Harbor</title>" notin msg

  test "an empty answer is the same fault":
    let empty: Requester = proc(meth: HttpMethod; url, body: string): HttpResult {.gcsafe.} =
      HttpResult(code: 200, body: "")
    check "HARBOR_API_URL" in failure(proc() = discard getArtifact(empty, "https://h", "p", "r", "t"))

  test "JSON with leading white space is read":
    let spaced: Requester = proc(meth: HttpMethod; url, body: string): HttpResult {.gcsafe.} =
      HttpResult(code: 200, body: "\n  [{\"name\":\"team\"}]")
    check listProjects(spaced, "https://h") == @["team"]

  test "JSON that is cut or broken is a Harbor error, not a parser exception":
    for broken in ["{", "[{\"name\":", "{\"tags\":[}", "[1,]"]:
      let text = broken
      let cut: Requester = proc(meth: HttpMethod; url, body: string): HttpResult {.gcsafe.} =
        HttpResult(code: 200, body: text)
      let msg = failure(proc() = discard getArtifact(cut, "https://h", "p", "r", "t"))
      check "JSON that cannot be read" in msg
      check "p/r:t" in msg
