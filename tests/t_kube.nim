import unittest2
import std/[sequtils, strutils, tables]
import yyjson
import kubeclient
import ../src/imagepin/kube
import fakes

proc imagesOf(json: string; source: Source): seq[ImageUse] =
  var doc = readJson(json)
  defer: doc.close()
  imagesOfObject(doc.root(), source)

suite "images of one object":
  test "a Pod: containers, init containers, and the digest from the status":
    let uses = imagesOf(podJson("ns", "p",
      @[("h/a/b:1", "docker-pullable://h/a/b@" & digestOf(1))],
      init = @[("h/a/i:1", "h/a/i@" & digestOf(2))]), sPods)
    check uses.len == 2
    check uses[0].image == "h/a/b:1"
    check uses[0].imageId.endsWith(digestOf(1))
    check uses[0].where == "ns/p"
    check uses[1].image == "h/a/i:1"
    check uses[1].imageId.endsWith(digestOf(2))

  test "a Pod that has not started has no imageID":
    let uses = imagesOf("""{"metadata":{"namespace":"n","name":"p"},"spec":{"containers":[{"name":"c","image":"h/a/b:1"}]}}""", sPods)
    check uses.len == 1
    check uses[0].imageId == ""

  test "an ephemeral container":
    let uses = imagesOf("""{"metadata":{"namespace":"n","name":"p"},"spec":{"containers":[],"ephemeralContainers":[{"name":"dbg","image":"h/a/debug:1"}]}}""", sPods)
    check uses.mapIt(it.image) == @["h/a/debug:1"]

  test "the template of a workload":
    for source in [sDeployments, sStatefulSets, sDaemonSets, sReplicaSets, sJobs]:
      let uses = imagesOf(workloadJson("ns", "w", @["h/a/b:1", "h/a/c:2"]), source)
      check uses.mapIt(it.image) == @["h/a/b:1", "h/a/c:2"]
      check uses.allIt(it.source == source and it.imageId == "")

  test "the template of a CronJob":
    let uses = imagesOf(cronJobJson("ns", "cj", @["h/a/job:7"]), sCronJobs)
    check uses.mapIt(it.image) == @["h/a/job:7"]

  test "a container without an image is skipped":
    check imagesOf(workloadJson("ns", "w", @[""]), sDeployments).len == 0

suite "sources":
  test "all, and a list":
    check parseSources("all").len == ord(high(Source)) + 1
    check parseSources("").len == ord(high(Source)) + 1
    check parseSources("pods, cronjobs") == @[sPods, sCronJobs]
    expect ValueError: discard parseSources("pods,nodes")

suite "listing":
  test "every page is read":
    let k = newFakeKube()
    k.pages[sPods] = @[
      listJson(@[podJson("n", "a", @[("h/a/x:1", "")])], next = "1"),
      listJson(@[podJson("n", "b", @[("h/a/y:1", "")])])]
    var uses: seq[ImageUse]
    let r = listSource(newClient("https://kube.test", k.requester()), sPods, uses)
    check r.ok
    check r.objects == 2
    check uses.mapIt(it.image) == @["h/a/x:1", "h/a/y:1"]
    check k.requests.len == 2
    check "limit=200" in k.requests[0]
    check "continue=1" in k.requests[1]

  test "an HTTP error makes the list incomplete":
    let k = newFakeKube()
    k.failCode[sCronJobs] = 403
    var uses: seq[ImageUse]
    let r = listSource(newClient("https://kube.test", k.requester()), sCronJobs, uses)
    check not r.ok
    check "403" in r.error

  test "a page that is not JSON makes the list incomplete":
    let k = newFakeKube()
    k.pages[sPods] = @["not json"]
    var uses: seq[ImageUse]
    let r = listSource(newClient("https://kube.test", k.requester()), sPods, uses)
    check not r.ok
    check "bad JSON" in r.error
