# Status

_Kind: reference._ Version 0.1.0, not released. Dates are absolute.

## Run on 2026-12-06

Machine: a Linux workstation (kernel 6.8), Nim 2.4.0 (the Docker build uses Nim 2.2.4 on Alpine), helm 3, promtool.

| What | Result |
|---|---|
| `nimble test`: 51 tests in 6 programs (reference parsing, Kubernetes lists and paging, Harbor calls, the cycle and the sweep with in-memory fakes, docs against code, the README try-it) | pass; results read from the JUnit XML in `build/test-results/` |
| `tests/e2e/run.sh` (a bash script then; now `tests/e2e/run.py`, see below): the real binary against a fake Kubernetes API and a fake Harbor over real HTTP (plain HTTP, no TLS), 12 checks, repeated 8 times | pass, 12 of 12 each time |
| `nimble testAlerts`: `promtool check rules` and 5 rule tests of the 7 alerts | pass (rules without a test: `ImagePinWriteFailing`, `ImagePinSweepFailing`, `ImagePinDryRun`) |
| `helm lint`, `helm template` | pass |
| `docker build` of the `Dockerfile` (Nim 2.2.4 on Alpine), start of the image without settings | image 9.75 MB; it exits with code 2 and the message for the missing setting |

## Run on 2026-12-06 after the move to nim-kubeclient 0.1.0

The Kubernetes calls now come from [nim-kubeclient](https://github.com/zystem/nim-kubeclient) (tag `v0.1.0`).

| What | Result |
|---|---|
| `nimble test` again, 51 tests, `build/test-results/` cleared first | pass; the README try-it (the real binary against the fake cluster) is one of them |
| `docker build` with the dependency fetched from the tag | works; nimble warns "underspecified version" for `#v0.1.0` (a tag, not a version range) |
| the image without settings, and with `CLUSTER_NAME` and `HARBOR_API_URL` but outside a cluster | exit code 2 and the message of the missing setting each time |

Not run after the move: the e2e script on its own (only through the README test), `nimble testAlerts`, `helm lint`. The chart did not change.

## Run on 2026-12-06 against a real API server

A real Kubernetes API server: k3s v1.31.4 in a Docker container on the workstation (TLS with the cluster's own CA, ServiceAccount tokens, RBAC). The binary ran on the host, not in a Pod, with `KUBE_API_URL`, `KUBE_TOKEN_FILE` and `KUBE_CA_FILE`. Harbor was still the fake one from `tests/e2e/fake_cluster.py` (plain HTTP). The cluster held 231 CronJobs, 2 Deployments (one scaled to zero) and 1 Pod that had not pulled its image.

| What | Result |
|---|---|
| The ClusterRole of the chart (`helm template … -s templates/rbac.yaml`) | the token can list pods, deployments and cronjobs, and cannot list secrets, create pods or delete cronjobs (`kubectl auth can-i`) |
| All 7 sources over TLS | all `imagepin_source_up` are 1; `imagepin_source_objects{kind="cronjobs"}` is 231, so the lists are read past the page size of 200 |
| Pins | 3 created in the first cycle (the Pod, the CronJob and the zero-replica Deployment), 0 in the second; the Pod has no `imageID` yet, so its digest came from the tag |
| The token file replaced by a token without rights while it ran | the next cycle logged the real `forbidden` messages of the API server, every `imagepin_source_up` went to 0, `sweep skipped`, `imagepin_last_success_timestamp_seconds` stayed, nothing was removed; with the good token back it went on |
| A Deployment and its Pod deleted | its pin was removed after the grace time; the pins of the zero-replica Deployment and of the CronJob stayed |
| A CA file of another authority | `certificate verify failed` for every source, nothing removed |

## Run on 2026-12-06 for the GitHub workflow

The steps of `ci.yml` were run by hand: the `test` job in both of its images, `ghcr.io/zystem/nim` 2.4.2 and 2.2.12 (from nim-alpine, pinned by digest), the `chart` job with promtool 3.13.6 and the `image` check. The workflow itself has not run on GitHub yet. A first try in the official `nimlang/nim:2.2.4-alpine` (that tag holds Nim 2.2.6) found a fault that Nim 2.4 on the workstation hid:

- On Nim 2.2.6, `std/net` `send` loops for ever when it writes the body of a request to a connection that the server has closed (fixed in 2.4). imagepin kept one connection to Harbor, so a Harbor proxy that closes it (an idle time, a request limit) would have hung a cycle at the POST of a tag. `t_readme` failed for this reason: the fake server closes after every answer. The Harbor transport now uses a connection for every request; the same change is in nim-kubeclient 0.1.1.
- imagepin now requires nim-kubeclient `v0.2.0` (the tag; it holds the same fix since 0.1.1). With the tag fetched from GitHub: 51 tests, 0 failures on Nim 2.4.2 and on 2.2.12; the alert tests with promtool 3.13.6 pass; the image built from the 2.4.2 base is 9.8 MB and stops with exit code 2 without settings.

## Run on 2026-12-06 after the bash scripts became Python

`tests/e2e/run.sh` and `tests/alerts/run.sh` are now `tests/e2e/run.py` and `tests/alerts/run.py` (the owner's rule: no bash). The e2e script prints the same twelve lines, and both can write JUnit XML (`--junit FILE`); `t_readme` also reads that XML. Run by hand: the e2e script (12 of 12; exit code 2 when a port is busy or the binary is missing), the alert script with promtool 2.51.0 (2 steps pass; exit code 2 and the name of the tool when `promtool` is missing), `nimble test` (51 tests, 0 failures).

## Not run

| What | Why it matters |
|---|---|
| **Against a real Harbor** | The Harbor calls follow the API v2.0 and the sibling project `harbor-vulnerabilities-exporter`, which shares the double encoding of repository names. Not checked on a real Harbor: that adding a tag to a multi-arch index works, what the answer is when a tag exists on another artifact, the `q=tags=~…` filter of the artifact list, and that a retention rule with the `always` template keeps a pinned image. |
| **Inside a real cluster** | Not run: imagepin as a Pod with the mounted ServiceAccount (`inClusterConfig` and the paths under `/var/run/secrets`), `helm install`, a token that the kubelet rotates (the test above only replaced the file), a continue token that expired (HTTP 410), a managed cluster of a cloud, and a busy cluster. The run above is on one node with a few hundred objects. |
| **TLS to Harbor** | The API server side was run with TLS (above). Harbor was reached over plain HTTP only. |
| `helm install`, the PodMonitor and the PrometheusRule in a running Prometheus Operator | rendered and checked with `promtool`, not applied |
| **Behaviour of the retention** of a real Harbor on a pinned and on an unpinned image | the drill in the [production checklist](production-checklist.md) |
| **A large cluster** | memory and time were not measured; lists are read 200 objects at a time |
| **A restart of the Pod during a sweep** | not run; the grace clock is in memory by design |

## Known limits

- A pin is removed only after a sweep, which needs a complete picture of the cluster: when one source cannot be read, pins are kept for ever until it is fixed (the alert says so).
- After a restart, pins of projects that no image of the cluster uses any more are found only if `SWEEP_PROJECTS` names the project.
- The process does not stop on SIGTERM until the next HTTP request arrives (a property of the `promlite` library that serves `/metrics`; the kubelet's probes send requests every few seconds, so a Pod still stops within a probe period).
