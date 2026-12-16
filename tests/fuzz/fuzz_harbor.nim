## Fuzz target of the readers of Harbor's answers (getArtifact, listProjects,
## listRepositories, listPinnedTags): the bytes are the body of a 200 answer.
## The only error that may be raised is HarborError.
import std/httpclient
import ../../src/imagepin/[harbor, httpx]
import harness

fuzzTarget(input):
  var calls = 0
  let req: Requester = proc(meth: HttpMethod; url, body: string): HttpResult {.gcsafe.} =
    inc calls
    # one page only: a second call (the next page) gets an empty list
    HttpResult(code: 200, body: if calls > 1: "[]" else: input)
  try:
    discard getArtifact(req, "https://h.example/api/v2.0", "p", "r", "t")
    calls = 0
    discard listProjects(req, "https://h.example/api/v2.0")
    calls = 0
    discard listRepositories(req, "https://h.example/api/v2.0", "p")
    calls = 0
    discard listPinnedTags(req, "https://h.example/api/v2.0", "p", "r", "imagepin-x")
  except HarborError:
    discard
