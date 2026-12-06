# Status

_Kind: reference._ Version 0.1.0, not released. Dates are absolute.

## Run on 2026-12-06

Machine: a Linux workstation (kernel 6.8), Nim 2.4.0 (the Docker build uses Nim 2.2.4 on Alpine), helm 3, promtool.

| What | Result |
|---|---|
| `nimble test`: 51 tests in 6 programs (reference parsing, Kubernetes lists and paging, Harbor calls, the cycle and the sweep with in-memory fakes, docs against code, the README try-it) | pass; results read from the JUnit XML in `build/test-results/` |
| `tests/e2e/run.sh`: the real binary against a fake Kubernetes API and a fake Harbor over real HTTP (plain HTTP, no TLS), 12 checks, repeated 8 times | pass, 12 of 12 each time |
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

Not run after the move: `tests/e2e/run.sh` on its own (only through the README test), `nimble testAlerts`, `helm lint`. The chart did not change.

## Not run

| What | Why it matters |
|---|---|
| **Against a real Harbor** | The Harbor calls follow the API v2.0 and the sibling project `harbor-vulnerabilities-exporter`, which shares the double encoding of repository names. Not checked on a real Harbor: that adding a tag to a multi-arch index works, what the answer is when a tag exists on another artifact, the `q=tags=~…` filter of the artifact list, and that a retention rule with the `always` template keeps a pinned image. |
| **Against a real cluster** | The only cluster that was reachable by `kubectl` from this machine did not answer (timeout). The shape of the lists follows the Kubernetes API, and the tests use JSON written by hand. |
| **TLS** to the API server and to Harbor | The code uses the OpenSSL context of Nim's standard library with a CA file. The runs above used plain HTTP. |
| `helm install`, the PodMonitor and the PrometheusRule in a running Prometheus Operator | rendered and checked with `promtool`, not applied |
| **Behaviour of the retention** of a real Harbor on a pinned and on an unpinned image | the drill in the [production checklist](production-checklist.md) |
| **A large cluster** | memory and time were not measured; lists are read 200 objects at a time |
| **A restart of the Pod during a sweep** | not run; the grace clock is in memory by design |

## Known limits

- A pin is removed only after a sweep, which needs a complete picture of the cluster: when one source cannot be read, pins are kept for ever until it is fixed (the alert says so).
- After a restart, pins of projects that no image of the cluster uses any more are found only if `SWEEP_PROJECTS` names the project.
- The process does not stop on SIGTERM until the next HTTP request arrives (a property of the `promlite` library that serves `/metrics`; the kubelet's probes send requests every few seconds, so a Pod still stops within a probe period).
