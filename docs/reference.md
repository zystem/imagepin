# Reference

_Kind: reference._ All settings are environment variables. Every one needs a restart of the Pod to change (the chart restarts the Pod when the Secret changes; for other values `helm upgrade` rolls the Deployment).

## Settings

| Variable | Required | Default | Meaning |
|---|---|---|---|
| `CLUSTER_NAME` | yes | none | Name of the cluster; it is in the metrics, and in the pin tag unless `PIN_TAG` is set. Lower case letters, digits, `.`, `-`; 40 characters at most. **Dangerous to change**: the tags with the old name stay in Harbor. |
| `PIN_TAG` | no | `imagepin-<CLUSTER_NAME>` | The tag that is put on the image in use in every repository (Helm: `pinTag`). 1 to 128 characters: letters, digits, `_`, `.`, `-`; not `.` or `-` first; anything else stops the start with exit code 2. **Must be different in every cluster that uses this Harbor**: two imagepins with one tag name take it from each other every cycle. The retention rule "always keep" must match it. **Dangerous to change**: the old tag stays on its images. |
| `HARBOR_API_URL` | yes | none | `https://harbor.example/api/v2.0` |
| `HARBOR_USERNAME` | no | empty | Robot account name. With both this and the password empty, the login is read from `HARBOR_DOCKERCONFIG`. |
| `HARBOR_PASSWORD` | no | empty | Robot account secret. |
| `HARBOR_DOCKERCONFIG` | no | empty | Path of a `.dockerconfigjson` (an image pull secret) that holds the login of Harbor: the entry whose host is one of `HARBOR_REGISTRY_HOSTS` (or the host of `HARBOR_API_URL`) is used. Read again every cycle, so a rotated Secret is followed. Used only when `HARBOR_USERNAME` and `HARBOR_PASSWORD` are empty. The chart sets it and mounts the Secret (`harbor.pullSecret`, or the first of `imagePullSecrets`). A missing or unusable file is logged (`no Harbor login`), and Harbor is called without a login (writes fail) until the file is good; when it turns bad after a good read, the earlier login is kept. |
| `HARBOR_CA_FILE` | no | empty (system store) | PEM file with the CA of Harbor. |
| `HARBOR_REGISTRY_HOSTS` | no | host of `HARBOR_API_URL` | Comma list of the hosts (with the port, if any) that name this Harbor in image references. |
| `SOURCES` | no | `all` | `all`, or a comma list of `pods,deployments,statefulsets,daemonsets,replicasets,jobs,cronjobs`. A smaller list pins less and never removes a pin of a kind that is not read, while it is incomplete: see the sweep rules in [how it works](how-it-works.md). |
| `DRY_RUN` | no | `false` | `1`, `true` or `yes`: nothing is written to Harbor. |
| `REFRESH_INTERVAL_SECONDS` | no | `300` | Time between cycles. |
| `UNPIN_AFTER_SECONDS` | no | `0` (never) | Grace time of the pin on a repository that the cluster does not use any more. `0`: the pin is never removed (no sweep, so the right `artifact: list` is not needed either). **Dangerous when small**: a short value removes the pin of an image that a CronJob needs next month. Keep it longer than the longest time between two runs of anything. |
| `SWEEP_INTERVAL_SECONDS` | no | `3600` | Time between scans for old pins. |
| `SWEEP_PROJECTS` | no | empty | Comma list of Harbor projects to scan besides those of the images in use now (and those that this process has seen). Needed to clean up after a project left the cluster completely, and after a restart. |
| `HTTP_TIMEOUT_SECONDS` | no | `30` | Timeout of one HTTP request. |
| `EXPORTER_PORT` | no | `9090` | Port of `/metrics` and `/healthz`. |
| `BIND_ADDRESS` | no | `0.0.0.0` | Address of the same. |
| `PROM_LITE_DATA_DIR` | no | `/data` | Directory for the metrics file; must be writable. |
| `KUBERNETES_SERVICE_HOST` | in a cluster | set by Kubernetes | Address of the API server. |
| `KUBERNETES_SERVICE_PORT` | no | `443` | Port of the API server. |
| `KUBE_API_URL` | no | empty | Development: the URL of the API (for example `kubectl proxy`, or the fake cluster of the tests). Then no token and no CA are used unless `KUBE_TOKEN_FILE` and `KUBE_CA_FILE` are set. |
| `KUBE_TOKEN_FILE` | no | `/var/run/secrets/kubernetes.io/serviceaccount/token` | Read again at every request (the token rotates). |
| `KUBE_CA_FILE` | no | `/var/run/secrets/kubernetes.io/serviceaccount/ca.crt` | CA of the API server. |

## Exit codes

`2`: a setting is missing or wrong (the message says which). The server runs until it is stopped otherwise.

## The pin tag

`PIN_TAG`, or `imagepin-<CLUSTER_NAME>` when it is not set (for example `imagepin-prod-1`): one tag per cluster, the same name in every repository, on the one image of the repository that the cluster uses (it moves when that image changes). A Harbor tag is 128 characters at most. Two clusters that use one Harbor must have different tags: with the same one they would take the tag from each other every cycle. The metric `imagepin_info` carries the tag in its label `pin_tag`.

## Rights in Kubernetes

`list` on `pods` (core), on `deployments`, `statefulsets`, `daemonsets`, `replicasets` (apps) and on `jobs`, `cronjobs` (batch), cluster wide. Nothing else, and no write.

## Endpoints

| Path | Meaning |
|---|---|
| `/metrics` | Prometheus text format; the last finished cycle, served from a file |
| `/healthz` | liveness and readiness |

## Metrics

| Metric | Type | Labels | Meaning |
|---|---|---|---|
| `imagepin_info` | gauge | `cluster`, `pin_tag`, `dry_run` | always 1; says which cluster this is and which tag it puts |
| `imagepin_cycles_total` | gauge | | cycles since the start |
| `imagepin_last_success_timestamp_seconds` | gauge | | end of the last cycle that read the whole cluster and had no failed image; `0` if none yet |
| `imagepin_cycle_duration_seconds` | gauge | | duration of the last cycle |
| `imagepin_images_in_use` | gauge | | distinct image references in the cluster, any registry |
| `imagepin_images_foreign` | gauge | | references of other registries (skipped) |
| `imagepin_images_unparseable` | gauge | | references that are not valid, or have no project |
| `imagepin_images_pinned` | gauge | | repositories whose pin is on the image that the cluster uses, after the cycle |
| `imagepin_images_unpinned` | gauge | | images in use that do not carry the pin because another image of the same repository does (a tag is on one image only); `0` when each repository has one image in use |
| `imagepin_images_missing` | gauge | | images in use that Harbor does not have |
| `imagepin_image_missing` | gauge | `project`, `repository`, `reference` | one per missing image; 1 |
| `imagepin_images_failed` | gauge | | images that could not be read or tagged in the cycle |
| `imagepin_pins_would_create` | gauge | | dry run only: pins that would be added |
| `imagepin_pins_would_move` | gauge | | dry run only: pins that would be moved to another image |
| `imagepin_pins_would_remove` | gauge | | dry run only: pins that would be removed |
| `imagepin_pins_stale` | gauge | | pins on repositories that the cluster does not use, found by the last sweep |
| `imagepin_pins_created_total` | counter | | pins added where there was none, since the start |
| `imagepin_pins_moved_total` | counter | | pins moved to another image, since the start |
| `imagepin_pins_removed_total` | counter | | pins removed from repositories that the cluster left, since the start |
| `imagepin_sweep_errors` | gauge | | errors in the last sweep |
| `imagepin_sweep_last_timestamp_seconds` | gauge | | start of the last sweep; `0` if none |
| `imagepin_dry_run` | gauge | | 1 in dry run |
| `imagepin_source_up` | gauge | `kind` | 1 when the list of this kind was read to the end |
| `imagepin_source_objects` | gauge | `kind` | objects read of this kind |
| `promlite_cache_ready` | gauge | | from the metrics library: a cycle has finished |
| `promlite_last_refresh_timestamp_seconds` | gauge | | the same, time of the last finished cycle |
| `promlite_refresh_failures_total` | counter | | cycles that ended with an exception |

## Alerts

All are in the chart, off by default: set `prometheusRule.enabled=true`. `<n>` is the refresh interval.

| Alert | Fires when | Severity | What to do |
|---|---|---|---|
| `ImagePinDown` | no `imagepin_info` of this cluster for 15 minutes | critical | [troubleshooting](troubleshooting.md#imagepindown) |
| `ImagePinCycleStale` | last success older than 3 × `<n>` for 10 minutes | warning | [troubleshooting](troubleshooting.md#imagepincyclestale) |
| `ImagePinImageMissing` | `imagepin_images_missing > 0` for 30 minutes | warning | [troubleshooting](troubleshooting.md#imagepinimagemissing) |
| `ImagePinSourceIncomplete` | `imagepin_source_up == 0` for 15 minutes | warning | [troubleshooting](troubleshooting.md#imagepinsourceincomplete) |
| `ImagePinWriteFailing` | `imagepin_images_failed > 0` for 30 minutes | warning | [troubleshooting](troubleshooting.md#imagepinwritefailing) |
| `ImagePinSweepFailing` | `imagepin_sweep_errors > 0` for 2 hours | warning | [troubleshooting](troubleshooting.md#imagepinsweepfailing) |
| `ImagePinDryRun` | `imagepin_dry_run == 1` for 24 hours | info | switch `dryRun` off |

## Chart values

See `helm/imagepin/values.yaml`; each value has a comment. Required: `clusterName`, `harbor.apiUrl`.
