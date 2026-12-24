# Security

_Kind: explanation._ What you can and cannot expect from imagepin in terms of security, the threats that were thought of, and why the design answers them. Each claim names the file or the test that keeps it true; what was not run is written "not run". How to report a vulnerability: [SECURITY.md](../SECURITY.md).

## What imagepin has and what it can do

imagepin runs as one Pod. It holds **two credentials**:

- the **token of its ServiceAccount**, which can only **list** Pods, Deployments, StatefulSets, DaemonSets, ReplicaSets, Jobs and CronJobs in the whole cluster (`helm/imagepin/templates/rbac.yaml`: the verb `list`, no `get`, no `watch`, no write, **no Secrets**);
- the **login of a Harbor robot account**, which should have the four rights of [Harbor setup](harbor-setup.md): list and read artifacts, create and delete tags.

With these two, the worst that a caller who controlled imagepin could do is: read the image names of the cluster, and create or delete a tag of the pinning name (`imagepin-<cluster>`, or `pinTag`) on artifacts that the robot account can reach. It cannot push an image, delete an artifact, or change anything in the cluster.

## What you can expect

| Expectation | Why it holds | Kept true by |
|---|---|---|
| TLS to Harbor and to the Kubernetes API is verified, with the system's CA certificates or the CA file that you give (`HARBOR_CA_FILE`, `KUBE_CA_FILE`). There is no setting that turns the check off. | the TLS context is made with `CVerifyPeer` | `src/imagepin/httpx.nim` (the only place that makes one); there is no `insecure` setting in [reference.md](reference.md) |
| The ServiceAccount cannot read Secrets, and imagepin never lists them. | the ClusterRole has no `secrets`; the Harbor login comes from a file that the kubelet mounts | `helm/imagepin/templates/rbac.yaml`, the end-to-end test of the mounted login (`tests/e2e/run.py`) |
| The password of Harbor is not written to the log or to an error message. | errors name the path and the host, never a value of the file | `t_pullsecret` ("the error never holds the password") |
| imagepin changes only its own tag. It never touches a tag that has another name, and a tag of another cluster has another name. | the tag name is checked at the start (`isValidClusterName`, `isValidTagName`); the sweep compares the name again | `t_imageref`, `t_harbor`, `t_pinner` |
| It does not trust what it reads. A Kubernetes object or a Harbor answer that is cut, wrong, or hostile is an error that is counted, not a crash and not a write. | every JSON that is read goes through a parser that reports an error, and the readers raise only their own error types | the four fuzz targets of [testing.md](testing.md#fuzzing); a fault found by the first run is mended with a test |
| A dry run writes nothing to Harbor. | `dryRun` is checked before every write | `t_pinner` |
| The container runs as a user without rights: not root, no added capabilities, a read-only root file system, `seccompProfile: RuntimeDefault`, no privilege escalation. | the defaults of the chart | `helm/imagepin/values.yaml`; `helm lint` in CI |
| The image and the chart that you pull are the ones that the project built. | both are signed with Sigstore (keyless), with a build provenance (GitHub artifact attestations); the shared release workflow of zystem/ci (signer of every signature from 0.2.5 on) checks the provenance before it publishes | [install.md](install.md), [status.md](status.md) (SLSA Build L2; L3 is not claimed) |

## What you cannot expect

- **No authentication on `/metrics`.** The metrics port (`EXPORTER_PORT`, default 9090) answers anyone who can reach the Pod, and it binds `0.0.0.0` by default (`BIND_ADDRESS`). The metrics hold counts, the cluster name, and the project, repository and reference of an image that Harbor does not have (`imagepin_image_missing`); no credential. Restrict it with a NetworkPolicy, or bind it to the Pod address of the scraper; the chart does not make a NetworkPolicy.
- **No protection against a Harbor robot account that is too strong.** imagepin uses what the account allows. Give it the four rights and no more ([harbor-setup.md](harbor-setup.md)).
- **No protection against someone who can edit the Deployment or read the Pod.** They can read the mounted login. Keep the namespace of imagepin closed.
- **The login is not rotated by imagepin.** The kubelet updates the mounted file; imagepin reads it again each cycle. It does not make a new robot account or a new password.
- **No audit log of its own.** What it did is in its log (`pinned`, `would pin`, `unpinned`, `failed`) and in the audit log of Harbor.
- **Not run:** a test against Harbor over HTTPS (the TLS verification is the standard library's; the test stand of the project is plain HTTP), and `cosign verify-attestation` of the provenance of the image.

## Trust boundaries

There are three places where imagepin meets something that it does not control. Each is crossed with a check:

1. **The Kubernetes API server** (answers with the objects of the cluster). Trusted to say what runs; not trusted to send well-formed data. The connection is TLS with verification; the answer is parsed by a parser that reports errors; the readers are fuzzed.
2. **Harbor** (answers with artifacts and tags). Trusted to keep the images; not trusted to answer well-formed JSON, and a proxy may answer with a web page. Same checks, and an answer that is not JSON names what to check.
3. **The operator's configuration and the mounted login file.** Trusted to be what the operator meant; checked at the start (the cluster name, the tag name, the Harbor URL and its end `/api/v2.0`), and a file that is missing or wrong is an error that is logged, without its content.

Nothing else enters: imagepin has no inbound API except `/metrics`, which only answers a request.

## Common weaknesses and what answers them

| Weakness | Answer |
|---|---|
| Injection into a URL or a request | the project, repository and tag names are encoded for the URL (twice for the slashes of a repository name, as the Harbor API needs) and the tag name is checked against the characters that Harbor accepts |
| Unvalidated input | an allowlist for names; a parser that reports errors for JSON; every reader raises its own error type only (fuzzed, with AddressSanitizer and UndefinedBehaviorSanitizer) |
| Memory errors (Nim compiles to C) | the fuzz targets run with the sanitizers on every pull request; ownership by ARC/ORC; no `cast` of memory in the program except the `gcsafe` casts of closures |
| Leaking a credential in a log or an error | errors name the path and the host, never a value; a test keeps it |
| Missing verification of TLS | the context verifies the peer, and there is no setting that turns it off |
| Too many rights | list-only RBAC without Secrets; four Harbor rights; a non-root container with no capabilities |
| A dependency that is vulnerable or replaced | exact versions in `imagepin.nimble`; images and actions pinned by digest or hash; Renovate for actions, images and the Nim packages; the thresholds of [SECURITY.md](../SECURITY.md) |
| A tampered release | signatures, build provenance, and a check of the provenance in the release job |

## The threats that were thought of

| Threat | Where it could come from | Answer |
|---|---|---|
| A man in the middle on the way to Harbor or to the API server | the network | TLS with verification and no off switch; the CA file can be given |
| A stolen Kubernetes token | a read of the Pod | the token can only list the workloads; no Secrets; no write |
| A stolen Harbor login | a read of the Pod, a leak in a log | the log never holds it (tested); the robot account should be limited to the projects that need it |
| A wrong or hostile Harbor answer (a proxy page, a cut body, a very large body) | Harbor, a proxy | a parse error is reported with what the answer started with and what to check; each request has a time limit (`HTTP_TIMEOUT_SECONDS`, default 30); fuzzed |
| A hostile object from the API server | a compromised API server | the readers are fuzzed; an object that is not what is expected is skipped or reported |
| A mistake that deletes images | the program | imagepin never deletes an artifact or an image; the only thing it removes is a tag of its own name, and only when `unpinAfterSeconds` is set (off by default) |
| A tampered release | the supply chain | signatures and provenance, an image pinned by digest in the Dockerfile, actions pinned by hash, Renovate, Scorecard; see [testing.md](testing.md) |
| A vulnerability in a dependency | the supply chain | exact versions in `imagepin.nimble`, and Renovate reads them with its own patterns ([dependencies.md](dependencies.md)) |

## The design principles that were applied

- **Least privilege**: list-only RBAC for the cluster, four rights for the robot account, a non-root container with no capabilities.
- **Secure by default**: TLS verified; `unpinAfterSeconds` off; monitors off; the chart makes no Secret with an empty login.
- **Fail safe**: a failed read or write is counted and the next cycle tries again; a missing image or login never stops the program or deletes anything.
- **Allowlist of input**: the cluster name and the tag name are checked against the characters that Harbor accepts, before anything is sent.
- **Small surface**: one HTTP endpoint (`/metrics`), no inbound API, no shell in the image, one binary.
- **Open design**: the code, the tests and the fuzz targets are public; there is no secret in the repository, and push protection of secrets is on.

## Limits that are known

- Renovate has no manager for nimble: the shared preset `zystem/renovatebot:nim` (extended by `renovate.json`) reads the lines of `imagepin.nimble` with regular expressions; a package that the preset does not know needs a rule there. The dependencies are few (`yyjson`, `promlite`, `nim-kubeclient`, `unittest2`, and the standard library), pinned by exact versions; they are also looked at when a release is made.
- There is no scanner of Nim source in Scorecard or CodeQL (no `SAST` points). The substitutes are the Clang Static Analyzer over the C that Nim generates ([testing.md](testing.md#static-analysis); it sees the C, not the Nim source, and some reports are judged false positives, each with its reason), the compiler's style and import checks, the tests, and fuzzing with AddressSanitizer and UndefinedBehaviorSanitizer.
- One maintainer ([GOVERNANCE.md](../GOVERNANCE.md)): a report is read and answered by one person.
