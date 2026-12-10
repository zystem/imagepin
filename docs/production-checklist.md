# Production checklist

_Kind: how-to (checklist)._ Tick each line before you rely on imagepin.

- [ ] **Robot account**: has only the four rights of [Harbor setup](harbor-setup.md); its secret is in a Secret (the pull secret named in `harbor.pullSecret`, or `harbor.existingSecret`), not in `values.yaml`. Its rotation is written down.
- [ ] **Retention rule** `imagepin-*` exists in every project with a retention policy, and the dry run of retention shows pinned images as kept.
- [ ] **Count rules** ("most recently pushed K"): K is higher by the number of images that the cluster runs from the repository, because a pin counts as a push ([Harbor setup](harbor-setup.md), step 2).
- [ ] **Dry run first**: the log was read, and every `ERROR` line explained.
- [ ] **`clusterName`** is final and unique in this Harbor.
- [ ] **`unpinAfterSeconds`** is longer than the longest time between two runs of any CronJob and any rollback you want to allow. `0` is allowed.
- [ ] **RBAC**: the ClusterRole is read only (as the chart makes it). imagepin has no right to read Secrets: the login comes as a mounted file. No other rights were added.
- [ ] **Network**: the Pod reaches the API server and Harbor (NetworkPolicy, egress). `harbor.caFile` is set if Harbor uses a private CA.
- [ ] **Monitoring**: `podMonitor.enabled` and `prometheusRule.enabled` are `true` (both are off by default) and the PodMonitor is picked up (check `imagepin_info` in Prometheus); the alerts reach a person. Fire each of `ImagePinDown` and `ImagePinImageMissing` once, on purpose, in a test cluster.
- [ ] **Logs** are collected: they are the record of every added, moved and removed pin.
- [ ] **Upgrades**: a new version runs first with `dryRun=true` in a test cluster. The chart uses strategy Recreate: there is a short gap, which is harmless.
- [ ] **Drill**: in a test project, pin an image, run Harbor retention that would delete it, and check that it stays. Then stop imagepin, remove the pin by hand and see retention delete it. Write down the date and the Harbor version. `python3 tests/harbor/run.py` does this against a test Harbor.
- [ ] **One image per repository**: `imagepin_images_unpinned` is 0, or you know which images are left to the retention rules.
