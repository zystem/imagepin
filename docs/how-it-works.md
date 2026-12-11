# How it works

_Kind: explanation._

## The problem

A Harbor retention policy decides by tag, by push time or by pull time. It knows nothing about the cluster. An image that a monthly CronJob needs can be older than the retention limit, and the day after it is deleted the job fails with `ImagePullBackOff`.

## What imagepin does in a cycle

1. It lists Pods, Deployments, StatefulSets, DaemonSets, ReplicaSets, Jobs and CronJobs in all namespaces (read only, 200 objects per request), and collects the image of every container, init container and ephemeral container. One rule: what is alive, or ended after the previous pass, is read; history is not. History is a ReplicaSet with 0 replicas (an old revision of a Deployment), and a Job or a Pod that ended before the previous pass (at the first pass after a start: everything that has ended). A Job or a Pod that started and ended between two passes is read at the next pass. Templates are not history and are always read: Deployment, StatefulSet, DaemonSet and CronJob, even scaled to zero or not yet run, because they say what runs next.
2. It drops the images of other registries. A registry is "this Harbor" when its host is in `HARBOR_REGISTRY_HOSTS` (default: the host of `HARBOR_API_URL`). Proxy-cache projects of this Harbor count.
3. For each distinct image it reads the artifact in Harbor. The digest comes from, in this order: the reference (`name@sha256:…`), the `imageID` that the kubelet reports for a running Pod, the tag that Harbor resolves now. So the image that really runs is the one that counts, and not what a mutable tag points to a minute later.
4. In every repository that the cluster uses, it makes sure that the tag `imagepin-<cluster>` is on the image in use. If the tag is on another image of that repository (the workload was updated), it takes the tag off that image and puts it on the new one: Harbor does not move a tag, it answers 409.
5. Only if `UNPIN_AFTER_SECONDS` is more than 0: at most every `SWEEP_INTERVAL_SECONDS`, it scans Harbor for repositories that carry the tag of this cluster but are not used by it any more, and takes the tag off the ones that were not used for `UNPIN_AFTER_SECONDS`.

## One tag per cluster and repository

The tag is `imagepin-<cluster>` unless you set another with `pinTag`, and is the same in every repository, so there is nothing to clean when an image is updated: the tag follows the image. The retention rule is one line: keep tags that match it (`imagepin-*` for the default names).

The price is that a tag name is on one artifact only in a repository (Harbor never puts one tag on two). So **one image per repository is protected**. If a cluster runs two images of one repository at the same time (a CronJob on an old version and a Deployment on a new one, a canary, two environments), the tag goes to the one that was pushed first, because retention takes the oldest first, and the others are counted in `imagepin_images_unpinned` and named in the log. That choice is the same in every cycle, so the tag does not jump.

Between the two calls of a move, nothing carries the tag. If imagepin stops there, the image is without the tag until the next cycle; the cycle counts it as failed and the log says so.

## Why the cluster name is in the tag

Two clusters can use one Harbor, each with its own imagepin. Each one looks for, moves and removes only its own tag (`imagepin-<its name>`), and another cluster's tag on the same image stays. A cluster named `a` is not confused with one named `a-b`: the names are compared whole.

## When the tag is removed from a repository, and when it is not

By default (`UNPIN_AFTER_SECONDS` is 0) it is never removed: the tag stays on the last image of a repository that no workload uses any more. If you want it to go, set the grace time. The tag is then removed only when all of these hold:

- every list of every source was read to the end in this cycle;
- at least one Pod was listed;
- no image failed in this cycle;
- the repository was not used for the whole grace time. The clock is in memory: after a restart every such repository starts its grace time again, so a restart can only make a tag live longer.

The sweep needs the right `artifact: list` in Harbor; the rest of imagepin does not.

The reason for the middle ones: a half-read cluster looks like "the image is not used", and removing tags on that picture would let retention delete images that run. The metrics say when this happens (`imagepin_source_up`, `imagepin_images_failed`).

## What imagepin does not do

- It does not push, pull, copy or delete images. It only adds, moves and removes its own tag.
- It does not know about images that no workload names.
- It does not create the retention rule: see [Harbor setup](harbor-setup.md).
- It does not pin an image that Harbor no longer has. It reports it (`imagepin_images_missing`, alert `ImagePinImageMissing`).
