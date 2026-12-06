# How it works

_Kind: explanation._

## The problem

A Harbor retention policy decides by tag, by push time or by pull time. It knows nothing about the cluster. An image that a monthly CronJob needs can be older than the retention limit, and the day after it is deleted the job fails with `ImagePullBackOff`.

## What imagepin does in a cycle

1. It lists Pods, Deployments, StatefulSets, DaemonSets, ReplicaSets, Jobs and CronJobs in all namespaces (read only, 200 objects per request), and collects the image of every container, init container and ephemeral container.
2. It drops the images of other registries. A registry is "this Harbor" when its host is in `HARBOR_REGISTRY_HOSTS` (default: the host of `HARBOR_API_URL`). Proxy-cache projects of this Harbor count.
3. For each distinct image it reads the artifact in Harbor. The digest comes from, in this order: the reference (`name@sha256:…`), the `imageID` that the kubelet reports for a running Pod, the tag that Harbor resolves now. This pins the image that really runs, and not what a mutable tag points to a minute later.
4. If the artifact does not carry the pin yet, it adds the tag `imagepin-<cluster>-<first 12 hex of the digest>`.
5. At most every `SWEEP_INTERVAL_SECONDS`, it scans Harbor for pins of this cluster that no image needs. A pin that was not wanted for `UNPIN_AFTER_SECONDS` is removed.

## Why one tag per artifact

In Harbor a tag name is one per repository: it points to one artifact. A single tag like `in-use` could pin one image per repository only. So the tag carries a part of the digest. The retention rule is one line: keep tags that match `imagepin-*`.

## Why the cluster name is in the tag

Two clusters can use one Harbor. Each removes only its own pins (`imagepin-<its name>-`), and an image that both use keeps the pin of the other when one leaves.

## When a pin is removed, and when it is not

A pin is removed only when all of these hold:

- `UNPIN_AFTER_SECONDS` is more than 0;
- every list of every source was read to the end in this cycle;
- at least one Pod was listed;
- no image failed in this cycle;
- the pin was not wanted for the whole grace time. The clock is in memory: after a restart every pin that is not wanted starts its grace time again, so a restart can only make a pin live longer.

The reason for the middle three: a half-read cluster looks like "the image is not used", and removing pins on that picture would let retention delete images that run. The metrics say when this happens (`imagepin_source_up`, `imagepin_images_failed`).

## What imagepin does not do

- It does not push, pull, copy or delete images. It only adds and removes its own tags.
- It does not know about images that no workload names.
- It does not create the retention rule: see [Harbor setup](harbor-setup.md).
- It does not pin an image that Harbor no longer has. It reports it (`imagepin_images_missing`, alert `ImagePinImageMissing`).
