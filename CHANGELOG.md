# Changelog

Each release has a section `## X.Y.Z - YYYY-MM-DD`. The release workflow takes the section of the tag as the notes of the GitHub release, and stops when there is none.

## Unreleased

- The login of Harbor can be an image pull secret: the chart value `harbor.pullSecret` (or the first of `imagePullSecrets`) names a Secret of type `kubernetes.io/dockerconfigjson` in the namespace; it is mounted into the Pod (`HARBOR_DOCKERCONFIG`) and read again every cycle. imagepin needs no right to read Secrets. `harbor.existingSecret` and `harbor.username`/`harbor.password` still work and take precedence. The chart no longer makes an empty Secret when no login is given.
- The chart no longer creates the PodMonitor and the PrometheusRule by default (`podMonitor.enabled` and `prometheusRule.enabled` are `false`); set them to `true` when the Prometheus Operator runs in the cluster. `/metrics` is served as before.

## 0.1.0 - 2026-12-08

First release.

- Reads the images that the cluster uses (Pods, and the templates of Deployments, StatefulSets, DaemonSets, ReplicaSets, Jobs and CronJobs) and keeps one tag per Harbor repository on the image in use, so that a Harbor retention rule can keep it.
- The tag is `imagepin-<cluster>` by default; the chart value `pinTag` (`PIN_TAG`) sets another name. On an update the tag moves to the new image. Of two images of one repository in use, the one pushed first carries the tag; the other is counted in `imagepin_images_unpinned`.
- An image that is missing in Harbor is counted (`imagepin_images_missing`), never a crash.
- Dry run (`dryRun`), an optional sweep of tags on repositories the cluster left (`unpinAfterSeconds`, off by default), Prometheus metrics, a PrometheusRule with alerts, a Helm chart.
- Image `ghcr.io/zystem/imagepin` for linux/amd64 only.
- Run against a real API server (k3s) and a real Harbor 2.15.4; not yet run as a Pod in a real cluster, and not against Harbor over HTTPS. See [docs/status.md](docs/status.md).
