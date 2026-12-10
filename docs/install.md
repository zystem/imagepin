# Install in a cluster

_Kind: how-to._ Prepare Harbor first: [Harbor setup](harbor-setup.md).

## 1. Get the image

A release (a tag `vX.Y.Z`) publishes the image `ghcr.io/zystem/imagepin:X.Y.Z` (linux/amd64 only) and the chart `oci://ghcr.io/zystem/charts/imagepin`, both signed with Sigstore by the release workflow. Version 0.1.0 is published (see [status](status.md)). To build the image yourself:

```bash
docker build -t ghcr.io/zystem/imagepin:0.1.0 .
```

Push it to a registry that the cluster can pull from (not necessarily Harbor; if it is Harbor, the image of imagepin is itself pinned by imagepin once it runs).

To check the signature of a published image (run on 2026-12-10 for 0.1.0, it passes):

```bash
cosign verify ghcr.io/zystem/imagepin:0.1.0 \
  --certificate-identity-regexp '^https://github.com/zystem/imagepin/.github/workflows/release.yml@refs/tags/v' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

The same command with `ghcr.io/zystem/charts/imagepin:0.1.0` checks the chart.

## 2. Install the chart

Required values: `clusterName` and `harbor.apiUrl`, and the robot account (`harbor.username` and `harbor.password`, or `harbor.existingSecret` with the keys `HARBOR_USERNAME` and `HARBOR_PASSWORD`).

Start with a dry run, which reads everything and writes nothing. From the published chart (needs no login; `helm template` of it with these values was run on 2026-12-10 and renders the image `ghcr.io/zystem/imagepin:0.1.0`; the install itself was not run):

```bash
helm upgrade --install imagepin oci://ghcr.io/zystem/charts/imagepin --version 0.1.0 \
  --namespace imagepin --create-namespace \
  --set clusterName=prod-1 \
  --set harbor.apiUrl=https://harbor.example/api/v2.0 \
  --set harbor.existingSecret=imagepin-harbor \
  --set dryRun=true
```

Chart 0.1.0 also creates a PodMonitor and a PrometheusRule; without the Prometheus Operator CRDs add `--set podMonitor.enabled=false --set prometheusRule.enabled=false`. (The next version has both off by default.)

From a checkout of the repository, use `helm/imagepin` in place of the `oci://` address and drop `--version`.

## 3. Look at what it would do

```bash
kubectl -n imagepin logs deploy/imagepin-imagepin
```

Lines like `dry run: would …` (add or move the tag `imagepin-prod-1` in `project/repo`) are what it would write. Lines starting with `ERROR` need a look: see [troubleshooting](troubleshooting.md). `cycle done: in use=… pinned=… missing=… failed=…` closes each cycle.

## 4. Switch the dry run off

```bash
helm upgrade imagepin oci://ghcr.io/zystem/charts/imagepin --version 0.1.0 \
  --namespace imagepin --reuse-values --set dryRun=false
```

The alert `ImagePinDryRun` reminds you after 24 hours if you forget.

## 5. Add the retention rule

Only now: [Harbor setup](harbor-setup.md), step 2. A rule that keeps `imagepin-*` before the pins exist protects nothing; pins without the rule protect nothing either.

## What the chart creates

A Deployment (1 replica, strategy Recreate), a ServiceAccount, a ClusterRole that may only `list` pods, deployments, statefulsets, daemonsets, replicasets, jobs and cronjobs, its binding, a Secret (unless `harbor.existingSecret`), and, only when you set `podMonitor.enabled=true` and `prometheusRule.enabled=true` (both are off by default; they need the Prometheus Operator CRDs), a PodMonitor and a PrometheusRule. `/metrics` is served in any case.
