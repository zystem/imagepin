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

suite "history is not read":
  const
    Since = 1_800_000_000.0                       # unix seconds: 2027-01-15T08:00:00Z
    Before = "2027-01-15T07:59:59Z"
    After = "2027-01-15T08:00:01Z"
    Img = "h/a/b:1"

  proc n(json: string; source: Source; since = Since): int =
    var doc = readJson(json)
    defer: doc.close()
    imagesOfObject(doc.root(), source, since).len


  test "with KeepAll everything is read":
    check n(replicaSetJson("n", "old", 0, @[Img]), sReplicaSets, KeepAll) == 1
    check n(jobJson("n", "j", @[Img], completionTime = Before), sJobs, KeepAll) == 1

  test "a ReplicaSet with 0 replicas is not read; with replicas, or without the field, it is":
    check n(replicaSetJson("n", "old", 0, @[Img]), sReplicaSets) == 0
    check n(replicaSetJson("n", "live", 3, @[Img]), sReplicaSets) == 1
    check n(workloadJson("n", "rs", @[Img]), sReplicaSets) == 1

  test "the templates are read whatever they say: scaled to zero, scheduled nowhere, never run":
    check n(replicaSetJson("n", "d", 0, @[Img]), sDeployments) == 1
    check n(replicaSetJson("n", "s", 0, @[Img]), sStatefulSets) == 1
    check n("""{"metadata":{"namespace":"n","name":"d"},"spec":{"template":{"spec":{"containers":[{"name":"c","image":"h/a/b:1"}]}}},"status":{"desiredNumberScheduled":0}}""", sDaemonSets) == 1
    check n(cronJobJson("n", "c", @[Img]), sCronJobs) == 1
    check n(cronJobJson("n", "c", @[Img], running = true), sCronJobs) == 1

  test "a Pod: running and pending are read; one that ended before the last pass is not; one that ended after it is":
    proc pod(phase, finished: string): string =
      let state = if finished.len > 0: """{"terminated":{"finishedAt":"""" & finished & """"}}""" else: "{}"
      """{"metadata":{"namespace":"n","name":"p"},"spec":{"containers":[{"name":"c","image":"h/a/b:1"}]},"status":{"phase":"""" &
        phase & """","containerStatuses":[{"name":"c","state":""" & state & "}]}}"
    check n(pod("Running", ""), sPods) == 1
    check n(pod("Pending", ""), sPods) == 1
    check n(pod("Succeeded", Before), sPods) == 0
    check n(pod("Failed", Before), sPods) == 0
    check n(pod("Succeeded", After), sPods) == 1
    check n(pod("Succeeded", ""), sPods) == 1          # no time to judge by: read it

  test "a Job: running, or ended after the last pass, is read; ended before it, not; failed is judged by its condition":
    check n(jobJson("n", "j", @[Img]), sJobs) == 1
    check n(jobJson("n", "j", @[Img], completionTime = Before), sJobs) == 0
    check n(jobJson("n", "j", @[Img], completionTime = After), sJobs) == 1
    check n(jobJson("n", "j", @[Img], failedAt = Before), sJobs) == 0
    check n(jobJson("n", "j", @[Img], failedAt = After), sJobs) == 1
    check n(jobJson("n", "j", @[Img], completionTime = "yesterday"), sJobs) == 1
