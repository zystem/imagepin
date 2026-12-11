import kubeclient
import unittest2
import std/[strutils, tables, sequtils, httpclient]
import ../src/imagepin/[pinner, kube, httpx, imageref]
import fakes

const
  Hour = 3600.0
  Cluster = "prod-1"

proc config(): Config =
  Config(cluster: Cluster, pinTag: pinTagName(Cluster), harborApi: HarborApi,
    harborHosts: @["harbor.test"], sources: parseSources("all"),
    unpinAfterSeconds: 7 * 24 * 3600, sweepIntervalSeconds: 3600)

let pin = pinTagName(Cluster)      # the same name in every repository

proc run(cfg: Config; k: FakeKube; h: FakeHarbor; state: var PinnerState;
    now: float): CycleStats =
  runCycle(cfg, newClient("https://kube.test", k.requester()), h.requester(), state, now)

suite "pinning":
  test "a running Pod is pinned by the digest of its status":
    let k = newFakeKube()
    k.pages[sPods] = @[listJson(@[podJson("n", "p",
      @[("harbor.test/team/app:v1", "harbor.test/team/app@" & digestOf(1))])])]
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["v1"])
    var st: PinnerState
    let s = run(config(), k, h, st, 1000)
    check s.pinned == 1
    check s.created == 1
    check h.tagsOf("team", "app", digestOf(1)) == @["v1", pin]
    check st.createdTotal == 1

  test "a second cycle writes nothing":
    let k = newFakeKube()
    k.pages[sPods] = @[listJson(@[podJson("n", "p",
      @[("harbor.test/team/app:v1", "harbor.test/team/app@" & digestOf(1))])])]
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["v1"])
    var st: PinnerState
    discard run(config(), k, h, st, 1000)
    let writes = h.writes.len
    let s = run(config(), k, h, st, 1300)
    check s.created == 0
    check s.pinned == 1
    check h.writes.len == writes

  test "a CronJob and a Deployment scaled to zero are pinned: no Pod runs them":
    let k = newFakeKube()
    k.pages[sPods] = @[listJson(@[podJson("n", "p", @[("harbor.test/team/web:1", "")])])]
    k.pages[sCronJobs] = @[listJson(@[cronJobJson("n", "nightly", @["harbor.test/team/job:7"])])]
    k.pages[sDeployments] = @[listJson(@[replicaSetJson("n", "idle", 0, @["harbor.test/team/idle:3"])])]
    let h = newFakeHarbor()
    h.add("team", "web", digestOf(1), @["1"])
    h.add("team", "job", digestOf(2), @["7"])
    h.add("team", "idle", digestOf(3), @["3"])
    var st: PinnerState
    let s = run(config(), k, h, st, 1000)
    check s.pinned == 3
    check pin in h.tagsOf("team", "job", digestOf(2))
    check pin in h.tagsOf("team", "idle", digestOf(3))

  test "a tag is resolved to the digest it has now":
    let k = newFakeKube()
    k.pages[sCronJobs] = @[listJson(@[cronJobJson("n", "j", @["harbor.test/team/job:7"], running = true)])]
    let h = newFakeHarbor()
    h.add("team", "job", digestOf(9), @["7"])
    var st: PinnerState
    discard run(config(), k, h, st, 1000)
    check h.tagsOf("team", "job", digestOf(9)) == @["7", pin]

  test "two references of one digest are one pin":
    let k = newFakeKube()
    k.pages[sDeployments] = @[listJson(@[
      workloadJson("n", "a", @["harbor.test/team/app:v1"]),
      workloadJson("n", "b", @["harbor.test/team/app@" & digestOf(1)])])]
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["v1"])
    var st: PinnerState
    let s = run(config(), k, h, st, 1000)
    check s.created == 1
    check h.writes.len == 1

  test "images of other registries are left alone":
    let k = newFakeKube()
    k.pages[sPods] = @[listJson(@[podJson("n", "p",
      @[("nginx:1", ""), ("quay.io/a/b:1", ""), ("harbor.test/team/app:1", "")])])]
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["1"])
    var st: PinnerState
    let s = run(config(), k, h, st, 1000)
    check s.foreign == 2
    check s.imagesInUse == 3
    check s.pinned == 1

  test "an image that Harbor does not have is reported, and the others go on":
    let k = newFakeKube()
    k.pages[sPods] = @[listJson(@[podJson("n", "p",
      @[("harbor.test/team/gone:1", ""), ("harbor.test/team/app:1", "")])])]
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["1"])
    var st: PinnerState
    let s = run(config(), k, h, st, 1000)
    check s.missing.len == 1
    check s.missing[0].repo == "gone"
    check s.pinned == 1
    check s.failed == 0

  test "a failed write is counted and the others go on":
    let k = newFakeKube()
    k.pages[sPods] = @[listJson(@[podJson("n", "p",
      @[("harbor.test/team/a:1", ""), ("harbor.test/team/b:1", "")])])]
    let h = newFakeHarbor()
    h.add("team", "a", digestOf(1), @["1"])
    h.add("team", "b", digestOf(2), @["1"])
    h.failPost = true
    var st: PinnerState
    let s = run(config(), k, h, st, 1000)
    check s.failed == 2
    check s.created == 0

  test "a dry run writes nothing":
    let k = newFakeKube()
    k.pages[sPods] = @[listJson(@[podJson("n", "p", @[("harbor.test/team/app:1", "")])])]
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["1"])
    var cfg = config()
    cfg.dryRun = true
    var st: PinnerState
    let s = run(cfg, k, h, st, 1000)
    check s.wouldCreate == 1
    check s.created == 0
    check h.writes.len == 0

  test "a reference without a project is counted, not sent to Harbor":
    let k = newFakeKube()
    k.pages[sPods] = @[listJson(@[podJson("n", "p", @[("harbor.test/app:1", "")])])]
    let h = newFakeHarbor()
    var st: PinnerState
    let s = run(config(), k, h, st, 1000)
    check s.unparseable == 1

  test "the tag moves with an update: taken off the old image, put on the new one":
    let k = newFakeKube()
    k.pages[sDeployments] = @[listJson(@[workloadJson("n", "d", @["harbor.test/team/app:v2"])])]
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["v1", pin], "2026-01-01T00:00:00.000Z")   # pinned before the update
    h.add("team", "app", digestOf(2), @["v2"], "2026-02-01T00:00:00.000Z")
    var st: PinnerState
    let s = run(config(), k, h, st, 1000)
    check s.moved == 1
    check s.created == 0
    check s.pinned == 1
    check h.tagsOf("team", "app", digestOf(1)) == @["v1"]
    check h.tagsOf("team", "app", digestOf(2)) == @["v2", pin]
    check h.writes.len == 2 and h.writes[0].startsWith("DELETE") and h.writes[1].startsWith("POST")
    check st.movedTotal == 1
    check run(config(), k, h, st, 1300).moved == 0     # and then nothing more is written
    check h.writes.len == 2

  test "two images of one repository run: the tag goes to the one pushed first, the other is counted":
    let k = newFakeKube()
    k.pages[sDeployments] = @[listJson(@[workloadJson("n", "d", @["harbor.test/team/app:v2"])])]
    k.pages[sCronJobs] = @[listJson(@[cronJobJson("n", "c", @["harbor.test/team/app:v1"], running = true)])]
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["v1"], "2026-01-01T00:00:00.000Z")
    h.add("team", "app", digestOf(2), @["v2"], "2026-02-01T00:00:00.000Z")
    var st: PinnerState
    var s = run(config(), k, h, st, 1000)
    check s.pinned == 1
    check s.unpinned == 1
    check h.tagsOf("team", "app", digestOf(1)) == @["v1", pin]
    check h.tagsOf("team", "app", digestOf(2)) == @["v2"]
    let writes = h.writes.len
    s = run(config(), k, h, st, 1300)
    check h.writes.len == writes                        # the same choice every cycle: no flapping
    # the CronJob goes: the tag follows the image that is left
    k.pages[sCronJobs] = @[listJson(@[])]
    s = run(config(), k, h, st, 1600)
    check s.moved == 1 and s.unpinned == 0
    check h.tagsOf("team", "app", digestOf(2)) == @["v2", pin]

  test "a dry run reports a move and writes nothing":
    let k = newFakeKube()
    k.pages[sDeployments] = @[listJson(@[workloadJson("n", "d", @["harbor.test/team/app:v2"])])]
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["v1", pin])
    h.add("team", "app", digestOf(2), @["v2"])
    var cfg = config()
    cfg.dryRun = true
    var st: PinnerState
    let s = run(cfg, k, h, st, 1000)
    check s.wouldMove == 1
    check s.moved == 0
    check h.writes.len == 0

  test "a move whose second call fails is a failure, and the next cycle puts the tag on":
    let k = newFakeKube()
    k.pages[sDeployments] = @[listJson(@[workloadJson("n", "d", @["harbor.test/team/app:v2"])])]
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["v1", pin])
    h.add("team", "app", digestOf(2), @["v2"])
    h.failPost = true
    var st: PinnerState
    var s = run(config(), k, h, st, 1000)
    check s.failed == 1
    check s.moved == 0
    check h.tagsOf("team", "app", digestOf(1)) == @["v1"]      # taken off, not put on
    h.failPost = false
    s = run(config(), k, h, st, 1300)
    check s.failed == 0
    check s.created == 1                                     # there was no holder any more
    check h.tagsOf("team", "app", digestOf(2)) == @["v2", pin]

  test "the tags of other clusters stay, and a cluster with a longer name is another cluster":
    let k = newFakeKube()
    k.pages[sDeployments] = @[listJson(@[workloadJson("n", "d", @["harbor.test/team/app:v1"])])]
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["v1", pinTagName("staging"), pinTagName("prod-1-extra")])
    var st: PinnerState
    let s = run(config(), k, h, st, 1000)
    check s.created == 1
    check h.tagsOf("team", "app", digestOf(1)) == @["v1", pinTagName("staging"), pinTagName("prod-1-extra"), pin]

  test "a tag name that is set replaces the default one, in the cycle and in the sweep":
    let k = newFakeKube()
    k.pages[sPods] = @[listJson(@[podJson("n", "p", @[("harbor.test/team/app:v1", "")])])]   # a sweep needs a Pod
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["v1"])
    h.add("team", "old", digestOf(2), @["1", "keep-prod"])     # not used any more: the sweep takes the tag off
    h.add("team", "old2", digestOf(3), @["1", pinTagName(Cluster)])   # the default name is not ours now
    var cfg = config()
    cfg.pinTag = "keep-prod"
    var st: PinnerState
    var s = run(cfg, k, h, st, 10 * Hour)
    check s.created == 1
    check h.tagsOf("team", "app", digestOf(1)) == @["v1", "keep-prod"]
    discard run(cfg, k, h, st, 10 * Hour + 8 * 24 * Hour)
    check h.tagsOf("team", "old", digestOf(2)) == @["1"]
    check h.tagsOf("team", "old2", digestOf(3)) == @["1", pinTagName(Cluster)]

  test "a tag that is on the image already is not written again (Harbor would answer 409)":
    let k = newFakeKube()
    k.pages[sDeployments] = @[listJson(@[workloadJson("n", "d", @["harbor.test/team/app:v1"])])]
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["v1", pin])
    var st: PinnerState
    let s = run(config(), k, h, st, 1000)
    check s.pinned == 1 and s.created == 0 and s.moved == 0
    check h.writes.len == 0

suite "taking the tag off a repository that the cluster left":
  proc scenario(k: FakeKube; h: FakeHarbor) =
    ## repo "old": carries the tag of this cluster, but no workload uses it any more
    k.pages[sPods] = @[listJson(@[podJson("n", "p", @[("harbor.test/team/app:1", "")])])]
    h.add("team", "app", digestOf(1), @["1"])
    h.add("team", "old", digestOf(2), @["1", pin])

  test "a pin lives through the grace time, then goes":
    let k = newFakeKube()
    let h = newFakeHarbor()
    scenario(k, h)
    var st: PinnerState
    let cfg = config()
    var s = run(cfg, k, h, st, 10 * Hour)        # first seen: the clock starts
    check s.sweepRan
    check s.stalePins == 1
    check s.removed == 0
    s = run(cfg, k, h, st, 10 * Hour + 24 * Hour)
    check s.removed == 0
    check pin in h.tagsOf("team", "old", digestOf(2))
    s = run(cfg, k, h, st, 10 * Hour + 7 * 24 * Hour + Hour)
    check s.removed == 1
    check h.tagsOf("team", "old", digestOf(2)) == @["1"]
    check st.removedTotal == 1
    check pin in h.tagsOf("team", "app", digestOf(1))

  test "a pin of the other cluster is never touched":
    let k = newFakeKube()
    let h = newFakeHarbor()
    scenario(k, h)
    h.add("team", "other", digestOf(5), @[pinTagName("staging")])
    var st: PinnerState
    for i in 0 .. 3:
      discard run(config(), k, h, st, (10 + 24 * i.float * 3) * Hour)
    check h.tagsOf("team", "other", digestOf(5)) == @[pinTagName("staging")]

  test "no sweep when a list failed: the picture is not complete":
    let k = newFakeKube()
    let h = newFakeHarbor()
    scenario(k, h)
    k.failCode[sCronJobs] = 403
    var st: PinnerState
    var s = run(config(), k, h, st, 10 * Hour)
    check not s.sweepRan
    s = run(config(), k, h, st, 30 * 24 * Hour)
    check not s.sweepRan
    check pin in h.tagsOf("team", "old", digestOf(2))

  test "no sweep when no Pod is listed":
    let k = newFakeKube()
    let h = newFakeHarbor()
    scenario(k, h)
    k.pages[sPods] = @[listJson(@[])]
    var st: PinnerState
    let s = run(config(), k, h, st, 10 * Hour)
    check not s.sweepRan

  test "no sweep when an image could not be handled":
    let k = newFakeKube()
    let h = newFakeHarbor()
    scenario(k, h)
    h.failPost = true
    h.add("team", "new", digestOf(7), @["1"])
    k.pages[sDeployments] = @[listJson(@[workloadJson("n", "d", @["harbor.test/team/new:1"])])]
    var st: PinnerState
    let s = run(config(), k, h, st, 10 * Hour)
    check s.failed == 2          # every write fails, for "app" and for "new"
    check not s.sweepRan

  test "unpin_after 0 means never":
    let k = newFakeKube()
    let h = newFakeHarbor()
    scenario(k, h)
    var cfg = config()
    cfg.unpinAfterSeconds = 0
    var st: PinnerState
    for i in 0 .. 3:
      let s = run(cfg, k, h, st, float(i) * 30 * 24 * Hour)
      check not s.sweepRan
    check pin in h.tagsOf("team", "old", digestOf(2))

  test "a dry run removes nothing":
    let k = newFakeKube()
    let h = newFakeHarbor()
    scenario(k, h)
    var cfg = config()
    cfg.dryRun = true
    var st: PinnerState
    discard run(cfg, k, h, st, 10 * Hour)
    let s = run(cfg, k, h, st, 30 * 24 * Hour)
    check s.wouldRemove == 1
    check h.writes.len == 0

  test "an image that is used again keeps its pin":
    let k = newFakeKube()
    let h = newFakeHarbor()
    scenario(k, h)
    var st: PinnerState
    discard run(config(), k, h, st, 10 * Hour)          # stale: clock starts
    k.pages[sPods] = @[listJson(@[podJson("n", "p",
      @[("harbor.test/team/app:1", ""), ("harbor.test/team/old:1", "")])])]
    discard run(config(), k, h, st, 10 * Hour + 6 * 24 * Hour)
    let s = run(config(), k, h, st, 10 * Hour + 9 * 24 * Hour)
    check s.removed == 0
    check pin in h.tagsOf("team", "old", digestOf(2))

suite "state":
  test "the last success is not moved by a cycle with an incomplete list":
    let k = newFakeKube()
    let h = newFakeHarbor()
    k.pages[sPods] = @[listJson(@[podJson("n", "p", @[("harbor.test/team/app:1", "")])])]
    h.add("team", "app", digestOf(1), @["1"])
    var st: PinnerState
    var s = run(config(), k, h, st, 1000)
    finishCycle(st, s, 1005)
    check st.lastSuccess == 1005
    k.failCode[sJobs] = 500
    s = run(config(), k, h, st, 2000)
    finishCycle(st, s, 2005)
    check st.lastSuccess == 1005
    check st.cycles == 2

suite "a Harbor URL that answers with its web page":
  test "every image fails once, nothing is written, the cycle goes on":
    let k = newFakeKube()
    k.pages[sPods] = @[listJson(@[podJson("a", "p", @[("harbor.test/team/x:1", ""), ("harbor.test/team/y:1", "")])])]
    let page: Requester = proc(meth: HttpMethod; url, body: string): HttpResult {.gcsafe.} =
      HttpResult(code: 200, body: "<!doctype html><html></html>")
    var state: PinnerState
    let stats = runCycle(config(), newClient("https://kube.test", k.requester()), page, state, 1000.0)
    check stats.failed == 2
    check stats.created == 0
    check stats.pinned == 0
    check stats.missing.len == 0

suite "old ReplicaSets":
  test "images of ReplicaSets with 0 replicas are neither pinned nor reported missing":
    let k = newFakeKube()
    k.pages[sPods] = @[listJson(@[podJson("n", "p", @[("harbor.test/team/app:2", "")])])]
    k.pages[sReplicaSets] = @[listJson(@[
      replicaSetJson("n", "app-old", 0, @["harbor.test/team/app:1", "harbor.test/team/gone:1"]),
      replicaSetJson("n", "app-new", 1, @["harbor.test/team/app:2"])])]
    let h = newFakeHarbor()
    h.add("team", "app", digestOf(1), @["1"])
    h.add("team", "app", digestOf(2), @["2"], "2026-02-01T00:00:00.000Z")
    var st: PinnerState
    let s = run(config(), k, h, st, 1000)
    check s.imagesInUse == 1
    check s.missing.len == 0
    check s.failed == 0
    check s.pinned == 1
    check s.unpinned == 0
    check pin in h.tagsOf("team", "app", digestOf(2))
    check pin notin h.tagsOf("team", "app", digestOf(1))

suite "old Jobs":
  proc cycle(k: FakeKube; h: FakeHarbor; st: var PinnerState; now: float): CycleStats =
    var c = config()
    c.sources = @[sJobs]
    run(c, k, h, st, now)

  test "the first pass reads only Jobs that have not ended; the next one, those that ended since the last pass":
    let k = newFakeKube()
    k.pages[sJobs] = @[listJson(@[
      jobJson("n", "running", @["harbor.test/team/live:1"]),
      jobJson("n", "old-done", @["harbor.test/team/old:1"], completionTime = "2027-01-01T00:00:00Z"),
      jobJson("n", "old-failed", @["harbor.test/team/oldf:1"], failedAt = "2027-01-01T00:00:00Z")])]
    let h = newFakeHarbor()
    h.add("team", "live", digestOf(1), @["1"])
    h.add("team", "old", digestOf(2), @["1"])
    h.add("team", "oldf", digestOf(3), @["1"])
    h.add("team", "quick", digestOf(4), @["1"])
    var st: PinnerState
    let t0 = 1_800_000_000.0      # 2027-01-15T08:00:00Z
    let s1 = cycle(k, h, st, t0)
    check s1.imagesInUse == 1
    finishCycle(st, s1, t0 + 1)
    # between the passes a Job started and ended: the next pass sees it, and still not the old ones
    k.pages[sJobs] = @[listJson(@[
      jobJson("n", "running", @["harbor.test/team/live:1"]),
      jobJson("n", "old-done", @["harbor.test/team/old:1"], completionTime = "2027-01-01T00:00:00Z"),
      jobJson("n", "quick", @["harbor.test/team/quick:1"], completionTime = "2027-01-15T08:02:00Z")])]
    let s2 = cycle(k, h, st, t0 + 300)
    check s2.imagesInUse == 2
    check pin in h.tagsOf("team", "quick", digestOf(4))
    check pin notin h.tagsOf("team", "old", digestOf(2))
    # and then it is history too
    finishCycle(st, s2, t0 + 301)
    let s3 = cycle(k, h, st, t0 + 600)
    check s3.imagesInUse == 1
