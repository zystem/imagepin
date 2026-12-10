# Harbor setup

_Kind: how-to._ Done once for the Harbor that the cluster uses.

## 1. A robot account

imagepin needs these rights, in every project whose images run in the cluster (a system-level robot with the rights on all projects is the simplest):

| Right | Used for |
|---|---|
| repository: list | only if the sweep is on (finding the repositories) |
| artifact: list | **only if the sweep is on** (`UNPIN_AFTER_SECONDS` more than 0): listing the artifacts that carry the pin. Without it every `sweep: list artifacts` answers 403 and the pins of repositories that the cluster left stay |
| artifact: read | reading the digest, the push time and the tags of an image, and finding the image that carries the pin |
| tag: create | adding the pin |
| tag: delete | taking the pin off an image (a move is a delete and a create) |

Where the login goes: an image pull secret (type `kubernetes.io/dockerconfigjson`, with an entry for the Harbor host) in the namespace of imagepin, named in `harbor.pullSecret` (or the first of `imagePullSecrets`). The chart mounts it, so imagepin needs no right to read Secrets. That account needs these rights, not only pull. Not in 0.1.0: there put the name and the secret of the robot in a Kubernetes Secret with the keys `HARBOR_USERNAME` and `HARBOR_PASSWORD` and give it as `harbor.existingSecret`.

## 2. A retention rule that keeps the pins

In every project that has a retention policy, add a rule:

- repositories: all (`**`);
- tags matching: the pin tag (by default `imagepin-<cluster>`; a pattern like `imagepin-*` covers the default tags of all clusters, or write the name you set in `pinTag`);
- what to retain: always (in the API the template is `always`; no count and no age).

A Harbor retention policy keeps an artifact when any rule keeps it, so this rule adds protection. Checked on Harbor 2.15.4 (see [status](status.md)): with this rule and a rule "the most recently pushed 1", the old image that carried a pin was kept, the image without a pin was removed, and the children of a pinned multi-arch index stayed.

**A pin counts as a push.** For "the most recently pushed K" Harbor takes, as the push time of an artifact, the time that its newest tag was created. A pin is a new tag, so an old image that is pinned looks like a new push and takes one of the K places. A move creates the tag again, on the new image, at that moment. Checked on Harbor 2.15.4: in a repository where the rule "most recently pushed 1" kept the newest image when nothing was pinned, the same rule kept the pinned old image and removed the image that really was the newest. The pin protects the image that runs; its cost falls on the other images of the repository. So set K higher by the number of images of this repository that the cluster runs. A rule by age (pushed within N days, or pulled within N days) was not checked.

Check it with the dry run of the retention policy in the Harbor UI: an image that carries a pin must not be in the list of what would be deleted; and look at which unpinned images the rule "most recently pushed" would remove.

## 3. Tag immutability

If a project has an immutability rule that matches `imagepin-*`, imagepin cannot remove its own pins. Exclude `imagepin-*` from the rule.

## 4. Several clusters

Each cluster gets its own `clusterName`. One robot account can serve all of them.
