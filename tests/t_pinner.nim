import kubeclient
import unittest2
import std/[strutils, tables, sequtils]
import ../src/imagepin/[pinner, kube, httpx, imageref]
import fakes

const
  Hour = 3600.0
  Cluster = "prod-1"

proc config(): Config =
  Config(cluster: Cluster, harborApi: HarborApi,
    harborHosts: @["harbor.test"], sources: parseSources("all"),
    unpinAfterSeconds: 7 * 24 * 3600, sweepIntervalSeconds: 3600)

proc pin(n: int): string = pinTagName(Cluster, digestOf(n))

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
    check h.tagsOf("team", "app", digestOf(1)) == @["v1", pin(1)]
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
    k.pages[sDeployments] = @[listJson(@[workloadJson("n", "idle", @["harbor.test/team/idle:3"])])]
    let h = newFakeHarbor()
    h.add("team", "web", digestOf(1), @["1"])
    h.add("team", "job", digestOf(2), @["7"])
    h.add("team", "idle", digestOf(3), @["3"])
    var st: PinnerState
    let s = run(config(), k, h, st, 1000)
    check s.pinned == 3
    check pin(2) in h.tagsOf("team", "job", digestOf(2))
    check pin(3) in h.tagsOf("team", "idle", digestOf(3))

  test "a tag is resolved to the digest it has now":
    let k = newFakeKube()
    k.pages[sCronJobs] = @[listJson(@[cronJobJson("n", "j", @["harbor.test/team/job:7"])])]
    let h = newFakeHarbor()
    h.add("team", "job", digestOf(9), @["7"])
    var st: PinnerState
    discard run(config(), k, h, st, 1000)
    check h.tagsOf("team", "job", digestOf(9)) == @["7", pin(9)]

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

suite "removing pins":
  proc scenario(k: FakeKube; h: FakeHarbor) =
    ## repo "old": pinned for this cluster, but no workload uses it any more
    k.pages[sPods] = @[listJson(@[podJson("n", "p", @[("harbor.test/team/app:1", "")])])]
    h.add("team", "app", digestOf(1), @["1"])
    h.add("team", "old", digestOf(2), @["1", pin(2)])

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
    check pin(2) in h.tagsOf("team", "old", digestOf(2))
    s = run(cfg, k, h, st, 10 * Hour + 7 * 24 * Hour + Hour)
    check s.removed == 1
    check h.tagsOf("team", "old", digestOf(2)) == @["1"]
    check st.removedTotal == 1
    check pin(1) in h.tagsOf("team", "app", digestOf(1))

  test "a pin of the other cluster is never touched":
    let k = newFakeKube()
    let h = newFakeHarbor()
    scenario(k, h)
    h.add("team", "other", digestOf(5), @[pinTagName("staging", digestOf(5))])
    var st: PinnerState
    for i in 0 .. 3:
      discard run(config(), k, h, st, (10 + 24 * i.float * 3) * Hour)
    check h.tagsOf("team", "other", digestOf(5)) == @[pinTagName("staging", digestOf(5))]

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
    check pin(2) in h.tagsOf("team", "old", digestOf(2))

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
    check pin(2) in h.tagsOf("team", "old", digestOf(2))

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
    check pin(2) in h.tagsOf("team", "old", digestOf(2))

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
