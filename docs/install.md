# Install in a cluster

_Kind: how-to._ Prepare Harbor first: [Harbor setup](harbor-setup.md).

## 1. Build and publish the image

```bash
docker build -t ghcr.io/zystem/imagepin:0.1.0 .
```

Push it to a registry that the cluster can pull from (not necessarily Harbor; if it is Harbor, the image of imagepin is itself pinned by imagepin once it runs).

## 2. Install the chart

Required values: `clusterName` and `harbor.apiUrl`, and the robot account (`harbor.username` and `harbor.password`, or `harbor.existingSecret` with the keys `HARBOR_USERNAME` and `HARBOR_PASSWORD`).

Start with a dry run, which reads everything and writes nothing:

```bash
helm upgrade --install imagepin helm/imagepin --namespace imagepin --create-namespace \
  --set clusterName=prod-1 \
  --set harbor.apiUrl=https://harbor.example/api/v2.0 \
  --set harbor.existingSecret=imagepin-harbor \
  --set dryRun=true
```

## 3. Look at what it would do

```bash
kubectl -n imagepin logs deploy/imagepin-imagepin
```

Lines like `dry run: would add tag imagepin-prod-1-… to project/repo@sha256:…` are what it would write. Lines starting with `ERROR` need a look: see [troubleshooting](troubleshooting.md). `cycle done: in use=… pinned=… missing=… failed=…` closes each cycle.

## 4. Switch the dry run off

```bash
helm upgrade imagepin helm/imagepin --namespace imagepin --reuse-values --set dryRun=false
```

The alert `ImagePinDryRun` reminds you after 24 hours if you forget.

## 5. Add the retention rule

Only now: [Harbor setup](harbor-setup.md), step 2. A rule that keeps `imagepin-*` before the pins exist protects nothing; pins without the rule protect nothing either.

## What the chart creates

A Deployment (1 replica, strategy Recreate), a ServiceAccount, a ClusterRole that may only `list` pods, deployments, statefulsets, daemonsets, replicasets, jobs and cronjobs, its binding, a Secret (unless `harbor.existingSecret`), a PodMonitor and a PrometheusRule (both on by default; they need the Prometheus Operator CRDs, otherwise set `podMonitor.enabled=false` and `prometheusRule.enabled=false`).
