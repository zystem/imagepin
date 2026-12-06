# Harbor setup

_Kind: how-to._ Done once for the Harbor that the cluster uses.

## 1. A robot account

imagepin needs these rights, in every project whose images run in the cluster (a system-level robot with the rights on all projects is the simplest):

| Right | Used for |
|---|---|
| repository: list | the sweep (finding old pins) |
| artifact: read | reading the digest and the tags of an image |
| tag: create | adding a pin |
| tag: delete | removing an old pin |

Put the name and the secret of the robot in a Kubernetes Secret with the keys `HARBOR_USERNAME` and `HARBOR_PASSWORD`. Robot names look like `robot$imagepin`: in a shell, quote the dollar sign.

## 2. A retention rule that keeps the pins

In every project that has a retention policy, add a rule:

- repositories: all (`**`);
- tags matching: `imagepin-*`;
- what to retain: always (in the API the template is `always`; no count and no age).

A Harbor retention policy keeps an artifact when any rule keeps it, so this rule only adds protection. This was not checked against a running Harbor yet: see [status](status.md). Check it with the dry run of the retention policy in the Harbor UI: an image that carries a pin must not be in the list of what would be deleted.

## 3. Tag immutability

If a project has an immutability rule that matches `imagepin-*`, imagepin cannot remove its own pins. Exclude `imagepin-*` from the rule.

## 4. Several clusters

Each cluster gets its own `clusterName`. One robot account can serve all of them.
