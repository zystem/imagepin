# Troubleshooting

_Kind: how-to, by message._ Find the line of the log (`kubectl -n imagepin logs deploy/imagepin`) or the name of the alert.

## Start-up messages

| Message | Meaning | What to do |
|---|---|---|
| `CLUSTER_NAME is required: …` | the name is missing or has a character that is not allowed | set `clusterName` |
| `HARBOR_API_URL env variable is required.` | no Harbor | set `harbor.apiUrl` |
| `PIN_TAG is not a valid tag: …` | `pinTag` has a character that a Harbor tag cannot have, or is longer than 128 | fix `pinTag` |
| `KUBERNETES_SERVICE_HOST is not set: not in a cluster. imagepin runs inside a cluster.` | started outside a cluster | run it in a cluster, or set `KUBE_API_URL` for development |
| `missing /var/run/secrets/kubernetes.io/serviceaccount/token. imagepin runs inside a cluster.` (or `…/ca.crt`) | the ServiceAccount token is not mounted into the Pod | do not turn off `automountServiceAccountToken` for the Pod |
| `cannot set up TLS (check KUBE_CA_FILE and HARBOR_CA_FILE): …` | a CA file is missing or not PEM | fix the path; mount the file with `extraVolumes` |
| `SOURCES: unknown source '…'` | a typo in `SOURCES` | use the names in the [reference](reference.md) |
| `… must be a whole number, got '…'` | a number setting is not a number | fix it |

## Messages in a cycle

| Message | Meaning | What to do |
|---|---|---|
| `cannot list <kind>: HTTP 403 for …` | the ServiceAccount may not list this kind | check the ClusterRole and its binding; images of this kind are not pinned and no pin is moved or removed until it works |
| `cannot list <kind>: HTTP 5xx / timeout` | the API server is busy or unreachable | it is tried again next cycle; if it stays, see `ImagePinSourceIncomplete` |
| `not in Harbor: <project>/<repo> <ref>` | the cluster uses an image that Harbor does not have | push it again; see `ImagePinImageMissing` |
| `HARBOR_API_URL is '…': the API of Harbor is at /api/v2.0 …` (at the start) | the URL does not end with `/api/v2.0`; Harbor answers any other address with its web page | set `harbor.apiUrl` to `https://harbor.example/api/v2.0` |
| `… Harbor answered HTTP 200 with something that is not JSON (it starts with '<!doctype html>'): check HARBOR_API_URL …` | the same fault seen on a request: every image fails (`failed=` counts them), nothing is written | the same fix; the line is logged once per cycle |
| `no Harbor login: neither HARBOR_USERNAME … nor HARBOR_DOCKERCONFIG is set …` (at the start) | no login is configured at all | set `harbor.pullSecret`, `harbor.existingSecret`, or `harbor.username` and `harbor.password` |
| `no Harbor login: … Harbor is called without one.` | `HARBOR_DOCKERCONFIG` is set and the file is not usable; the message says why: the file does not exist (the Secret named in `harbor.pullSecret` is missing or has no key `.dockerconfigjson`), is not JSON, or has no entry for the Harbor host | create the Secret (type `kubernetes.io/dockerconfigjson`) in the namespace of imagepin, or fix its entry; the kubelet puts the file in the running Pod within about a minute, no restart is needed |
| `pull secret not read, the earlier login is kept: …` | the file was good before and is not now (the Secret was deleted or replaced) | restore the Secret; the login of the last good read is used meanwhile |
| `<project>/<repo> <ref>: … HTTP 401` | wrong robot name or secret (or the mounted pull secret holds another account) | fix the Secret; the log line `Harbor login is from the pull secret in <path>` says it is the mounted one |
| `<project>/<repo> <ref>: … HTTP 403` | the robot lacks a right in that project | see [Harbor setup](harbor-setup.md), step 1 |
| `add tag … HTTP 409, the tag is on another artifact of the repository` | the pin is on another artifact and imagepin did not take it off (it was put there between the read and the write, perhaps by a second imagepin with the same `clusterName`) | check that no other imagepin has this cluster's name. The next cycle moves the tag. A 409 for the same artifact is not an error: the pin is there |
| `the tag … was taken off … and could not be put on …` | a move was cut in the middle: the delete worked, the add did not | the image is without the pin until the next cycle puts it on; look at the line after the colon for the cause (the right `tag: create`, tag immutability) |
| `<project>/<repo>: <n> images are in use, and a tag is on one image only …` | one repository has more than one image in use | not an error: see `imagepin_images_unpinned` and the [FAQ](faq.md) |
| `add tag … HTTP 403` | the robot may not create tags | see [Harbor setup](harbor-setup.md), step 1 (tag: create), and tag immutability rules |
| `'<image>' has no project in its name` | a reference of the Harbor host without `project/repo` | the image cannot be in Harbor under that name; fix the workload |
| `bad image reference: …` or `unsupported digest in …` | a container image field imagepin cannot read | fix the workload |
| `sweep skipped: the picture of the cluster is not complete` | a list failed, or no Pod was listed, or an image failed | not an error by itself: pins are kept. Fix the cause that the lines before it name |
| `sweep: list repositories … HTTP …` / `sweep: list artifacts … HTTP 403` | the sweep (only on with `UNPIN_AFTER_SECONDS` > 0) cannot read Harbor | check the rights of the robot (repository: list, artifact: list; checked: without `artifact: list` every project answers 403 and the pins stay) |
| `dry run: would add tag …` / `would remove tag …` | `DRY_RUN` is on | this is what a real run would write |

## Alerts

### ImagePinDown

No metrics of this cluster for 15 minutes. Is the Pod running (`kubectl -n imagepin get pods`)? Is `podMonitor.enabled` set (it is off by default), and is the PodMonitor picked up by Prometheus (its `labels` must match what your Prometheus selects: `podMonitor.labels`)? While it is down, nothing is pinned, and nothing is removed.

### ImagePinCycleStale

The last good cycle is older than three intervals. A cycle is good when every list was read to the end and no image failed. Read the log: the lines before the last `cycle done` name the cause.

### ImagePinImageMissing

The cluster uses images that Harbor does not have. List them: `imagepin_image_missing` has one series per image (`project`, `repository`, `reference`). Either retention removed them before imagepin was installed, or a push never happened. Push the image again; pods that restart on a new node fail until you do.

### ImagePinSourceIncomplete

The `kind` label says which list fails. Usually the ClusterRole lacks the kind. Pins are not removed while this lasts, and images of that kind are not pinned.

### ImagePinWriteFailing

Harbor refuses reads or writes for some images: the `ERROR` lines name the image and the HTTP code. Usually the rights of the robot.

### ImagePinSweepFailing

The scan for old pins fails. Old pins stay until it works. The `sweep:` lines name the call.
