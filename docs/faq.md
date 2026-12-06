# FAQ

_Kind: explanation, short answers._

**Does imagepin delete images?** No. It adds and removes tags that start with `imagepin-<cluster>-`. Harbor's retention and garbage collection delete.

**What if imagepin is down for a day?** Pins stay. Nothing is removed while it is down. Retention keeps the pinned images.

**What if it is down for a month, and a new image was deployed?** That image has no pin, and retention may remove it as soon as it is old enough. The alert `ImagePinDown` is there for that.

**I use `latest`.** The digest that runs is pinned (taken from the Pod status). When `latest` moves, the new digest is pinned at the next cycle, and the old one loses its pin after the grace time.

**Does it pin every architecture of a multi-arch image?** It pins the artifact that the node reports: normally the index. Whether the retention of your Harbor keeps the children of a retained index was not checked: see [status](status.md).

**Why does a ReplicaSet count?** A Deployment keeps its old ReplicaSets for `rollback`. Their images must be there on `kubectl rollout undo`. Set `SOURCES` without `replicasets` to turn it off.

**Two clusters, one Harbor?** Give each its own `clusterName`. Each removes only its own pins.

**Can I rename the cluster?** Pins with the old name stay for ever, since nobody removes them. Remove them by hand (tags that start with `imagepin-<old>-`), or keep the old instance running until the grace time has passed.

**Does it need to run inside the cluster?** Yes (it uses the ServiceAccount). For development, `KUBE_API_URL` points to `kubectl proxy`.

**The image of imagepin itself?** If it is in Harbor, it is pinned like any other once it runs.
