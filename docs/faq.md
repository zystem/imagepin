# FAQ

_Kind: explanation, short answers._

**Does imagepin delete images?** No. It adds, moves and removes its own tag, `imagepin-<cluster>`. Harbor's retention and garbage collection delete.

**What if imagepin is down for a day?** The tag stays where it is. Nothing is moved or removed while it is down. Retention keeps the pinned images.

**What if it is down for a month, and a new image was deployed?** That image has no tag (the tag is still on the old one), and retention may remove the new one as soon as it is old enough. The alert `ImagePinDown` is there for that.

**Can a pin push a newer image out of a rule like "keep the latest 10"?** Yes: Harbor counts the creation of the pin tag as a push, so each pinned old image takes a place. Set the count higher by the number of images the cluster runs from that repository. See [Harbor setup](harbor-setup.md), step 2.

**I use `latest`.** The digest that runs is the one that gets the tag (taken from the Pod status). When `latest` moves, the tag moves to the new digest at the next cycle.

**Does it pin every architecture of a multi-arch image?** It puts the tag on the artifact that the node reports: normally the index. Checked on Harbor 2.15.4: a tag on an index is accepted, a tag on a child manifest is accepted too, and after a retention run the children of a pinned index were still there. See [status](status.md).

**Why does a ReplicaSet count, and which?** A ReplicaSet with replicas is a running (or just started) revision of a Deployment, and its image is pinned. A ReplicaSet with 0 replicas is an old revision that a Deployment keeps for `rollback`: it is **not read**, so its image is neither pinned nor reported as missing. What was in Harbor before imagepin started is not its business, and an image of an old revision that Harbor already removed could not be restored by a pin anyway. If a rollback is wanted, the new revision starts to carry replicas and is pinned then; the rule of your retention policy protects the older images. Set `SOURCES` without `replicasets` to read none.

**What is not read, and why?** History: a ReplicaSet with 0 replicas, and a Job or a Pod that ended before the previous pass. Nothing needs those images any more, and what ran before imagepin started is not its business. A Job or a Pod that started and ended between two passes is still there at the next pass (`ttlSecondsAfterFinished` and the history limits of the CronJob keep it for a while), and is read, so a short one is not missed. At the first pass after a start only what has not ended is read. The templates (Deployment, StatefulSet, DaemonSet, CronJob) are always read.

**Two clusters, one Harbor?** Give each its own `clusterName` and its own imagepin. The tags are `imagepin-<name>`, so they do not meet; each imagepin touches only its own. Two clusters with one name would take the tag from each other every cycle.

**Two images of one repository run in the cluster (an old CronJob, a new Deployment).** A tag name is on one image only, so one of them is pinned: the one pushed first. The other is counted in `imagepin_images_unpinned` and named in the log. If that matters, use a retention rule that keeps it by other means (a tag of its own, a count).

**Can I rename the cluster?** The tag `imagepin-<old>` stays for ever on the images that had it, since nobody removes it. Remove it by hand, or keep the old instance running with a grace time until it is gone.

**Does it need to run inside the cluster?** Yes (it uses the ServiceAccount). For development, `KUBE_API_URL` points to `kubectl proxy`.

**The image of imagepin itself?** If it is in Harbor, it is pinned like any other once it runs.
