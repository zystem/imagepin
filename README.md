# imagepin

[![OpenSSF Best Practices](https://www.bestpractices.dev/projects/18309/badge)](https://www.bestpractices.dev/projects/18309) [![OpenSSF Scorecard](https://api.securityscorecards.dev/projects/github.com/zystem/imagepin/badge)](https://scorecard.dev/viewer/?uri=github.com/zystem/imagepin)

imagepin puts a tag on every image that runs in a Kubernetes cluster, in Harbor, so that Harbor's tag retention does not delete it.

## When to use it, and when not

Use it when Harbor retention policies delete images by age or by count, and some of the images that your cluster runs are old: a CronJob that runs once a month, a Deployment scaled to zero, a rollback target, a Pod that restarts on a new node and pulls again.

Do not use it when:

- Harbor does not delete anything (no retention policy): there is nothing to protect.
- You want to protect images that no workload names (for example "the last good release"): imagepin only knows what the cluster uses. Pin those by hand.
- The cluster pulls from a registry that is not Harbor: imagepin skips those images (it counts them).

## The parts

```
 Kubernetes API                     imagepin                        Harbor
 ┌──────────────┐  list (read only) ┌─────────────┐  GET artifact   ┌───────────────┐
 │ Pods         │ ────────────────► │ every 5 min │ ──────────────► │ project/repo  │
 │ Deployments  │                   │             │  POST / DELETE  │  digest ← tag │
 │ StatefulSets │                   │ /metrics ◄──┼── Prometheus    │  imagepin-    │
 │ DaemonSets   │                   │ /healthz    │  tag (a move)   │  <cluster>    │
 │ ReplicaSets  │                   └─────────────┘                 └───────┬───────┘
 │ Jobs         │                                                           │
 │ CronJobs     │                          retention rule: keep  imagepin-* ┘
 └──────────────┘
```

Pods show what runs now. The templates of the other kinds show what will run: a CronJob has no Pod between two runs, and a Deployment scaled to zero has none at all.

## Install in a cluster

The chart and the image are public and signed. You need a robot account in Harbor first: [Harbor setup](docs/harbor-setup.md), step 1. Start with a dry run, which reads everything and writes nothing:

```bash
helm upgrade --install imagepin oci://ghcr.io/zystem/charts/imagepin --version 0.2.3 \
  --namespace imagepin --create-namespace \
  --set clusterName=prod-1 \
  --set harbor.apiUrl=https://harbor.example/api/v2.0 \
  --set harbor.pullSecret=harbor-pull \
  --set dryRun=true
```

`clusterName` becomes the name of the tag (`imagepin-prod-1`; `pinTag` sets another one). `harbor.pullSecret` is the name of an image pull secret (type `kubernetes.io/dockerconfigjson`) in this namespace that holds the login of Harbor: the chart mounts it, so imagepin needs no right to read Secrets. That account needs the rights of [Harbor setup](docs/harbor-setup.md), not only pull. Instead of it you can give `harbor.existingSecret` (a Secret with `HARBOR_USERNAME` and `HARBOR_PASSWORD`). The PodMonitor and the PrometheusRule are made only with `--set podMonitor.enabled=true --set prometheusRule.enabled=true` (they need the Prometheus Operator CRDs).

See what it would do:

```bash
kubectl -n imagepin logs deploy/imagepin
```

Lines `dry run: would …` are the writes; `cycle done: in use=… pinned=… missing=… failed=…` closes each cycle. Then switch the dry run off:

```bash
helm upgrade imagepin oci://ghcr.io/zystem/charts/imagepin --version 0.2.3 \
  --namespace imagepin --reuse-values --set dryRun=false
```

Last, add the retention rule that keeps `imagepin-*` ([Harbor setup](docs/harbor-setup.md), step 2): the pins protect nothing without it. Checking the signature, building the image yourself and everything else: [install](docs/install.md). Not run yet: this install in a real cluster (see [status](docs/status.md)).

## Try it without a cluster

For development and for a first look. You need Nim 2.2 or later, `nimble`, `python3` and `curl`. No cluster, no Harbor: the try-it runs the real program against a small fake Kubernetes API and a fake Harbor that start on `127.0.0.1`.

```bash
nimble install -y --depsOnly
```

```bash
nimble buildPinner
```

```bash
python3 tests/e2e/run.py
```

It prints what it checked (the output below is complete; the run takes about three seconds):

<!-- tryit-output -->
```
ok   Pod image is pinned
ok   CronJob image is pinned
ok   scaled-to-zero Deployment image is pinned
ok   the pin moved with the update
ok   of two images of one repository, the one pushed first carries the pin
ok   the pin of a repository that the cluster left is removed after the grace time
ok   the original tags are kept
ok   a foreign image is counted, not pinned
ok   five repositories carry the pin
ok   the second image of a repository is counted as unpinned
ok   every request to Harbor carried the login from the mounted pull secret
ok   pins added once, not every cycle
ok   one pin moved
ok   one pin removed
ok   nothing is missing
ok   all sources up
ok   a success was recorded
```
<!-- /tryit-output -->

In that run the fake cluster has one Pod, a Deployment scaled to zero, a CronJob, a Deployment that was just updated, and a repository with two images in use; the fake Harbor has one more repository that carries an old pin of this cluster. imagepin tags the three images that the cluster uses, moves the tag of one repository to its new image, and removes the tag from a repository that the cluster does not use any more after one second (`UNPIN_AFTER_SECONDS=1` in the script).

Next: [how it works](docs/how-it-works.md), then [install it in a cluster](#install-in-a-cluster).

## Ways to install

| Way | Use for | Page |
|---|---|---|
| Helm chart `oci://ghcr.io/zystem/charts/imagepin` (or `helm/imagepin` in a checkout) | a cluster (test or production) | [above](#install-in-a-cluster), [install](docs/install.md) |
| `tests/e2e/run.py` | trying it, tests | [above](#try-it-without-a-cluster) |
| The binary (`nimble buildPinner`, `build/imagepin`) | development; it needs a cluster to read, or `KUBE_API_URL` for a proxy | [reference](docs/reference.md) |
| The `Dockerfile` | building the image that the chart runs | [install](docs/install.md) |

## Words used here

| Word | Meaning |
|---|---|
| pin | the tag `imagepin-<cluster>` (or the name you set with `pinTag`), on the one image of a repository that the cluster uses; it moves when the image is updated |
| cycle | one read of the cluster and one round of pinning (every `REFRESH_INTERVAL_SECONDS`) |
| sweep | optional: a scan of Harbor for repositories that carry the pin but that the cluster does not use any more; it runs at most every `SWEEP_INTERVAL_SECONDS` |
| grace time | how long the pin stays on a repository that the cluster left (`UNPIN_AFTER_SECONDS`; 0, the default, is for ever) |
| source | one kind of Kubernetes object that is read: pods, deployments, … |
| artifact | what Harbor stores under a digest: an image or a multi-arch index |

## The other documents

| You want to | Read |
|---|---|
| know why it works this way | [how it works](docs/how-it-works.md) |
| install it, in detail | [install](docs/install.md), [Harbor setup](docs/harbor-setup.md), [production checklist](docs/production-checklist.md) |
| look a setting, metric or alert up | [reference](docs/reference.md) |
| fix a problem | [troubleshooting](docs/troubleshooting.md), [FAQ](docs/faq.md) |
| know what was tested | [status](docs/status.md) |
| contribute | [testing](docs/testing.md) |

All pages are listed, with their kind, in [docs/README.md](docs/README.md).

## Status

Version 0.2.3 (released on 2026-12-17): the image `ghcr.io/zystem/imagepin:0.2.3` and the chart `oci://ghcr.io/zystem/charts/imagepin`, both signed, see [install](docs/install.md). Changes: [CHANGELOG.md](CHANGELOG.md). See [status](docs/status.md) for what was run and what was not. In short: unit tests and the fake-cluster run pass; it was run against a real API server (k3s) and a real Harbor 2.15.4, over TLS to the API server and plain HTTP to Harbor; it was not run as a Pod in a real cluster, and not against Harbor over HTTPS.

## License

MIT, see [LICENSE](LICENSE). Third-party notices: [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES).
