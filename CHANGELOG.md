# Changelog

Each release has a section `## X.Y.Z - YYYY-MM-DD`. The release workflow takes the section of the tag as the notes of the GitHub release, and stops when there is none.

## 0.2.2 - 2026-12-11

- History is not read any more: a ReplicaSet with 0 replicas (an old revision that a Deployment keeps for a rollback), and a Job or a Pod that ended before the previous pass (at the first pass after a start: everything that has ended). Their images are neither pinned nor reported as missing, so a cluster with a long history no longer has the alert `ImagePinImageMissing` and hundreds of `not in Harbor` lines about images that no Pod needs. What is alive is read as before, a Job or a Pod that started and ended between two passes too, and so are the templates (Deployment, StatefulSet, DaemonSet, CronJob), even scaled to zero.

## 0.2.1 - 2026-12-11

Clearer errors for two common faults: `HARBOR_API_URL` without `/api/v2.0`, and no login:

- Harbor answers a wrong URL with its web page (HTTP 200, HTML). That was reported as `yyjson failed to parse JSON string` for every image, thousands of lines a cycle. Now the error says that Harbor answered with something that is not JSON, what it starts with, and that `HARBOR_API_URL` must end with `/api/v2.0`; it is logged once for the cycle (`failed=` in the line of the cycle counts the images).
- At the start, a `HARBOR_API_URL` that does not end with `/api/v2.0` is logged as an error.
- At the start, no login at all (no `HARBOR_USERNAME`/`HARBOR_PASSWORD` and no `HARBOR_DOCKERCONFIG`) is logged as an error, with the Helm values that set one.
- Docs: the name of the Deployment is `imagepin` when the release is called `imagepin` (the examples said `imagepin-imagepin`); the run of 0.2.0 in a real cluster is in `docs/status.md`.

## 0.2.0 - 2026-12-11

Read before you upgrade from 0.1.0: the chart changed.

- **The login of Harbor can be an image pull secret.** The chart value `harbor.pullSecret` (or the first of `imagePullSecrets`) names a Secret of type `kubernetes.io/dockerconfigjson` in the namespace; it is mounted into the Pod (`HARBOR_DOCKERCONFIG`, `optional`, so a missing Secret does not stop the Pod) and read again every cycle. imagepin needs no right to read Secrets. `harbor.existingSecret` and `harbor.username`/`harbor.password` still work and take precedence.
- **No empty Secret.** When no login is given at all, the chart no longer makes a Secret with empty values; imagepin then logs `no Harbor login` and calls Harbor without one.
- **No monitors by default.** The PodMonitor and the PrometheusRule are made only when `podMonitor.enabled` and `prometheusRule.enabled` are `true`. `/metrics` is served as before. If you relied on the old default, set both to `true`.
- New settings `HARBOR_DOCKERCONFIG` (the chart sets it).
- The README starts with the install in a cluster (`helm upgrade --install … oci://ghcr.io/…`).

## 0.1.0 - 2026-12-08

First release.

- Reads the images that the cluster uses (Pods, and the templates of Deployments, StatefulSets, DaemonSets, ReplicaSets, Jobs and CronJobs) and keeps one tag per Harbor repository on the image in use, so that a Harbor retention rule can keep it.
- The tag is `imagepin-<cluster>` by default; the chart value `pinTag` (`PIN_TAG`) sets another name. On an update the tag moves to the new image. Of two images of one repository in use, the one pushed first carries the tag; the other is counted in `imagepin_images_unpinned`.
- An image that is missing in Harbor is counted (`imagepin_images_missing`), never a crash.
- Dry run (`dryRun`), an optional sweep of tags on repositories the cluster left (`unpinAfterSeconds`, off by default), Prometheus metrics, a PrometheusRule with alerts, a Helm chart.
- Image `ghcr.io/zystem/imagepin` for linux/amd64 only.
- Run against a real API server (k3s) and a real Harbor 2.15.4; not yet run as a Pod in a real cluster, and not against Harbor over HTTPS. See [docs/status.md](docs/status.md).
