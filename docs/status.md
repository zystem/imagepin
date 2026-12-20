# Status

_Kind: reference._ Version 0.2.3, released on 2026-12-17; 0.2.2, 0.2.1 and 0.2.0 on 2026-12-11, 0.1.0 on 2026-12-10. Dates are absolute.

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

## Run on 2026-12-07 against a real Harbor

Harbor v2.15.4 (the official Helm chart 1.19.4), minimal: no Trivy, no metrics, in a test cluster, behind an nginx Ingress over plain HTTP. imagepin was the real binary, with a fake Kubernetes API that lists real digests; the images were pushed with `crane` (single-layer images, and multi-arch indexes of two platforms made in that Harbor). The robot had only the rights of [Harbor setup](harbor-setup.md). The run is `tests/harbor/run.py`: 31 checks, all pass. (The first runs of that day were made with the earlier scheme, one tag per digest; the findings about Harbor hold for both, and the scheme was then changed to one moving tag per cluster. The table is for the scheme that is in the code.)

| What | Result |
|---|---|
| Pin a single-arch image, a multi-arch **index**, the image of a CronJob, of a Deployment scaled to zero | pinned with `imagepin-<cluster>`; added once, not again in later cycles |
| The workload is updated (the tag is on the old image, the cluster runs the new one) | the tag is **moved**: taken off the old image, put on the new one; the other tags of both images stay |
| Two images of one repository run at once (a Deployment and a CronJob) | the tag is on the one pushed first, the other is counted in `imagepin_images_unpinned`; the choice is the same every cycle |
| A repository that the cluster does not use any more, with the tag of this cluster | removed after the grace time (the sweep) |
| The filter `q=tags=~imagepin-` of the artifact list | works: it returns the pinned artifacts and only them |
| Add a tag that is already on the artifact | **409** (found by the run; imagepin treated it as an error, now it reads the artifact and accepts it; unit tests added) |
| Add a tag name that is on another artifact of the repository | **409**; Harbor does not move the tag (so a move is a delete and an add) |
| A tag on a child manifest of an index | 201 (accepted) |
| Delete a tag that is gone | 404 (accepted by imagepin) |
| A robot with only the rights of the table in Harbor setup | **could not remove old pins** until the right `artifact: list` was added to the table: every `list artifacts` of the sweep answered 403. The sweep is off by default now, and the right is needed only with it |
| An image that Harbor does not have (retention removed the image of a CronJob while imagepin ran) | imagepin **did not stop**: it kept its cycles, logged `not in Harbor` each time, counted the image in `imagepin_images_missing`, `failed` stayed 0 |
| A real retention policy (rule 1: most recently pushed 1; rule 2: always keep `imagepin-*`) | the pinned old image and the children of the pinned index were kept; an unpinned image was removed |
| The same policy in a repository with no pins (control) | kept the newest image and only it |
| **The cost of a pin** | **the pinned old image took the slot of the newest** ("most recently pushed 1" kept the old pinned image and removed the really newest). Harbor takes the creation time of the newest tag as the push time. Documented in Harbor setup, the FAQ and the checklist |
| **The cost of one tag per repository** | in the repository with two images in use, the image that did not get the tag was removed by the same retention run (the image of the CronJob). Documented in the FAQ and how it works |

Not covered by this run, see below: HTTPS to Harbor, rules by age or by pull, a Harbor behind a proxy that closes connections, a large repository, garbage collection after retention, and other Harbor versions.

## Release workflow, added on 2026-12-08

`.github/workflows/release.yml` (see [testing](testing.md#release)). What was run on 2026-12-08, on the workstation:

| What | Result |
|---|---|
| `tools/test_release.py`: 11 tests of `tools/release.py` (tag form, versions in `imagepin.nimble` and `Chart.yaml`, the CHANGELOG section, the branch check, the digest of `helm push`), with fakes for git and helm | pass; results read from the JUnit XML |
| `tools/release.py check --tag v0.1.0` on this repository, with the real git | pass |
| `helm package helm/imagepin` | makes `imagepin-0.1.0.tgz` |

Run on GitHub on 2026-12-10, by the tag `v0.1.0` (moved to the merge commit of the workflow, as the first tag stood on a commit without it): the CI jobs, the checks of `tools/release.py`, the image and the chart pushed, signed and the release made, all steps green (run 48608977527). Then, from the workstation and with an empty Docker config (no login): `crane digest` of the image and of the chart answers, so both packages are public; `cosign verify` with the identity of the workflow passes for both; `docker run` of the pushed image without settings exits with code 2.

Not run then: the chart in a cluster (done on 2026-12-11, see below), `cosign verify-attestation` of the provenance, `actionlint`.

## Login from the mounted pull secret, run on 2026-12-10

On the workstation: `tests/t_pullsecret.nim` (13 tests: the host of an `auths` key, `auth` and `username`/`password` entries, several entries, bad base64, a missing file, a file that is not JSON, a file without the host, a rotated file, no password in an error); the e2e run with a fake Harbor that answers 401 to any request without the login, and the login only in a docker config file (17 checks, the new one: every request carried it and none was denied); `helm template` of the chart in six cases (no login: nothing is mounted; `harbor.pullSecret`, first of `imagePullSecrets`, both (the first wins); `harbor.username`: a Secret; `harbor.existingSecret`).

Not run: a pull secret in `.dockercfg` format (not read: only `kubernetes.io/dockerconfigjson`). The rest was run in a real cluster, see below.

## Release 0.2.0, run on 2026-12-11

The tag `v0.2.0` on the merge commit of the version bump; the release workflow (run 48680045482) went green in all steps. Then, from the workstation with an empty Docker config (no login): `crane digest` of the image `ghcr.io/zystem/imagepin:0.2.0` and of the chart `ghcr.io/zystem/charts/imagepin:0.2.0` answers, so both are public; `cosign verify` with the identity of the workflow passes for both; the image without settings exits with code 2; `helm template` of the published chart with `harbor.pullSecret=harbor-pull` renders the image `0.2.0`, the variable `HARBOR_DOCKERCONFIG` and the Secret volume `harbor-pull`.

Not run: `cosign verify-attestation` of the provenance. The chart in a cluster: see the run of 2026-12-11 below.

## Release 0.2.1, run on 2026-12-11

The tag `v0.2.1` on the merge commit of the change (run 48685366018, all steps green). From the workstation with an empty Docker config (no login): the image and the chart of 0.2.1 can be pulled, so both are public; `cosign verify` with the identity of the workflow passes for both; the image without settings exits with code 2 and names `CLUSTER_NAME`.

## Release 0.2.2, run on 2026-12-11

The tag `v0.2.2` on the merge commit of the version bump (run 48690315876, all steps green). From the workstation with an empty Docker config (no login): the image and the chart of 0.2.2 can be pulled, so both are public; `cosign verify` with the identity of the workflow passes for both; the image without settings exits with code 2. This release does not read history (old ReplicaSets, ended Jobs and Pods); the tests of that rule are in `t_kube` and `t_pinner`.

## Release 0.2.3, run on 2026-12-17

The tag `v0.2.3` on the merge commit of the version bump (run 49938392590, all steps green). This is the first release with the build provenance of the chart archive and the check `gh attestation verify` inside the release job; both steps ran and passed. From the workstation with an empty Docker config (no login): the image (`sha256:26977238ad85f99329816f8a5e39edf559684e59cc13f40be53448785c604b51`) and the chart (`sha256:ace71af2a6ef5e8163ae397ea2e0b33e46f7cbdd3e266184346bdaa635d7e1ff`) of 0.2.3 can be pulled, so both are public; `cosign verify` with the identity of the workflow passes for both; `gh attestation verify` passes for the image (`oci://ghcr.io/zystem/imagepin:0.2.3`) and for the downloaded `imagepin-0.2.3.tgz` (exit code 0, its output was not kept); the image without settings exits with code 2. The release has the assets `imagepin-0.2.3.tgz`, `imagepin-0.2.3.tgz.intoto.jsonl`, `SHA256SUMS` and `SHA256SUMS.sigstore.json`. SLSA Build L2 is claimed, not L3. Not run: `cosign verify-attestation`, and whether the Scorecard check `Signed-Releases` counts the `.intoto.jsonl` (it is read on the next Scorecard run).

## Release 0.2.5, run on 2026-12-20

The tag `v0.2.5` (annotated, SSH-signed; GitHub shows it as Verified) on the merge commit `a7a4db8`, run 50691738200, all jobs green. It is the first release signed and published by the shared workflow `release-program.yml` of zystem/ci (v0.1.1, `cb5dca8`); the job `build` of this repository made the image and the chart, the job `release` did the rest. Release assets: `imagepin-0.2.5.tgz`, `imagepin-0.2.5.tgz.intoto.jsonl`, `imagepin-v0.2.5.spdx.json` (SBOM of the source), `SHA256SUMS`, `SHA256SUMS.sigstore.json`. The image is `sha256:da542226be3ca486ed21f70a734e69e49df46c7afdc67116d063ffbbc5cf0ef9`, the chart `sha256:1b02f84538a1d3c9fb2e4fc2b395b8d1b98de6c3c55e1f5577f4e5010b56f357`.

- Run here: `gh attestation verify` with `--signer-workflow zystem/ci/.github/workflows/release-program.yml` for `oci://ghcr.io/zystem/imagepin:0.2.5` and for `imagepin-0.2.5.tgz`: exit code 0 for both (the command prints nothing when its output is not a terminal).
- Run by the session of zystem/ci on the same day, reported to this session, not repeated here: `gh attestation verify` of the archive with the bundle and with the SPDX predicate, `cosign verify-blob` of `SHA256SUMS`, `sha256sum -c`, provenance and `cosign verify` of the image and of the chart (all OK), and the SBOM lists 15 packages.
- Not run: the Scorecard result for 0.2.5 (the last published result is from before the tag: `Signed-Releases` 8, `Packaging` 10, total 7.1), and a release made by the second maintainer.

## Run in a real cluster on 2026-12-11

Chart 0.2.0 from `oci://ghcr.io/zystem/charts/imagepin`, installed in a test namespace of the home cluster (Talos, kube context `admin@home`) with the test Harbor 2.15.4 of the same cluster (the Service of Harbor, plain HTTP; `harbor.registryHosts` the public host), a robot account with the rights of Harbor setup (plus `artifact: list`) in a pull Secret `harbor-pull` of type `kubernetes.io/dockerconfigjson`, set as `harbor.pullSecret`; a Deployment with 0 replicas that names an image of a private project. Everything was removed afterwards.

| What | Result |
|---|---|
| The Pod starts with the mounted pull secret | yes; the log says `Harbor login is from the pull secret in /etc/imagepin/pull/.dockerconfigjson`; no Role for Secrets exists |
| Dry run (`dryRun=true`) | `dry run: would add tag imagepin-trial to imagepin-demo/app@sha256:…`, nothing written; the cycle read 139 images of the cluster |
| `dryRun=false` | `added tag imagepin-trial …`; Harbor shows the tags `imagepin-trial` and `1.0` on the image |
| The Secret is deleted while imagepin runs | after about 100 s the log says `pull secret not read, the earlier login is kept`; the cycles go on with the old login |
| The Pod is restarted with the Secret missing (`optional: true`) | the Pod starts; `no Harbor login … Harbor is called without one`; the private image fails with HTTP 401 (`failed=1`) |
| The Secret is created again | about 110 s later imagepin logs the login again, no restart needed, and the next cycle is clean (`failed=0`, `pinned=1`) |

The first install found a fault in these docs: with the release name `imagepin` the Deployment is called `imagepin`, not `imagepin-imagepin` (fixed in the same change).

Not run: HTTPS to Harbor, a managed cluster of a cloud, a Harbor that is not this one, `cosign verify-attestation`.

## Not run

| What | Why it matters |
|---|---|
| **Against a real Harbor**, what remains | Run on Harbor 2.15.4 over HTTP (above). Not run: **HTTPS** to Harbor, retention rules by age or by pull (a pin may reset an age clock; not checked), a Harbor behind a proxy that closes idle connections, garbage collection after a retention run, a large repository, other Harbor versions, and a robot made by the Harbor UI instead of the API. |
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
