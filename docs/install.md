# Install in a cluster

_Kind: how-to._ Prepare Harbor first: [Harbor setup](harbor-setup.md).

## 1. Get the image

A release (a tag `vX.Y.Z`) publishes the image `ghcr.io/zystem/imagepin:X.Y.Z` (linux/amd64 only) and the chart `oci://ghcr.io/zystem/charts/imagepin`, both signed with Sigstore by the release workflow. The versions are in [CHANGELOG.md](../CHANGELOG.md); what was run is in [status](status.md). To build the image yourself:

```bash
docker build -t ghcr.io/zystem/imagepin:0.2.5 .
```

Push it to a registry that the cluster can pull from (not necessarily Harbor; if it is Harbor, the image of imagepin is itself pinned by imagepin once it runs).

To check the signature of a published image up to 0.2.4 (run for 0.1.0, 0.2.0, 0.2.1, 0.2.2 and 0.2.3, it passed):

```bash
cosign verify ghcr.io/zystem/imagepin:0.2.4 \
  --certificate-identity-regexp '^https://github.com/zystem/imagepin/.github/workflows/release.yml@refs/tags/v' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

The same command with `ghcr.io/zystem/charts/imagepin:0.2.4` checks the chart.

**From the first release made with the shared workflow of zystem/ci**, the signer is that workflow, not `release.yml` of this repository. Run for 0.2.5 on 2026-12-20: `cosign verify` of the image, of the chart and of `SHA256SUMS` passed (run by the session of zystem/ci; the output is not shown here).

```bash
cosign verify ghcr.io/zystem/imagepin:X.Y.Z \
  --certificate-identity-regexp '^https://github.com/zystem/ci/.github/workflows/release-program.yml@refs/tags/v' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

From 0.2.3 on, the image and the chart archive also have a signed build provenance (GitHub artifact attestations, SLSA Build L2; L3 is not claimed). The bundle of the archive is a release asset, `imagepin-X.Y.Z.tgz.intoto.jsonl`. The release job runs both checks below on its own files and stops if one fails. Run for 0.2.5 on 2026-12-20, with `--signer-workflow zystem/ci/.github/workflows/release-program.yml`: both commands ended with exit code 0. `gh` prints nothing when its output is not a terminal, so the exit code is the evidence; run on a terminal to see the policy and the signer.

```bash
gh attestation verify oci://ghcr.io/zystem/imagepin:X.Y.Z --repo zystem/imagepin --signer-workflow zystem/ci/.github/workflows/release-program.yml
gh attestation verify imagepin-X.Y.Z.tgz --repo zystem/imagepin --signer-workflow zystem/ci/.github/workflows/release-program.yml
```

## 2. Install the chart

Required values: `clusterName`, `harbor.apiUrl` and the login of Harbor (below).

The login of Harbor is an **image pull secret** (a Secret of type `kubernetes.io/dockerconfigjson` with an entry for the Harbor host) in the namespace of imagepin: give its name as `harbor.pullSecret`, or the first of the chart value `imagePullSecrets` is used. The chart mounts it into the Pod as a file; the kubelet reads it and keeps it up to date, so imagepin needs **no right to read Secrets** and no Role is made. The account must have the four rights of [Harbor setup](harbor-setup.md), not only pull. If the Secret does not exist (yet), the Pod still starts: imagepin logs `no Harbor login` and tries again every cycle. Instead you can give `harbor.existingSecret` (keys `HARBOR_USERNAME` and `HARBOR_PASSWORD`) or `harbor.username` and `harbor.password`; then the pull secret is not mounted.

Start with a dry run, which reads everything and writes nothing. From the published chart (it needs no login to pull; the install itself was not run):

```bash
helm upgrade --install imagepin oci://ghcr.io/zystem/charts/imagepin --version 0.2.5 \
  --namespace imagepin --create-namespace \
  --set clusterName=prod-1 \
  --set harbor.apiUrl=https://harbor.example/api/v2.0 \
  --set harbor.pullSecret=harbor-pull \
  --set dryRun=true
```

The PodMonitor and the PrometheusRule are made only with `--set podMonitor.enabled=true --set prometheusRule.enabled=true`; they need the Prometheus Operator CRDs.

From a checkout of the repository, use `helm/imagepin` in place of the `oci://` address and drop `--version`.

## 3. Look at what it would do

```bash
kubectl -n imagepin logs deploy/imagepin
```

Lines like `dry run: would …` (add or move the tag `imagepin-prod-1` in `project/repo`) are what it would write. Lines starting with `ERROR` need a look: see [troubleshooting](troubleshooting.md). `cycle done: in use=… pinned=… missing=… failed=…` closes each cycle.

## 4. Switch the dry run off

```bash
helm upgrade imagepin oci://ghcr.io/zystem/charts/imagepin --version 0.2.5 \
  --namespace imagepin --reuse-values --set dryRun=false
```

The alert `ImagePinDryRun` reminds you after 24 hours if you forget.

## 5. Add the retention rule

Only now: [Harbor setup](harbor-setup.md), step 2. A rule that keeps `imagepin-*` before the pins exist protects nothing; pins without the rule protect nothing either.

## What the chart creates

A Deployment (1 replica, strategy Recreate), a ServiceAccount, a ClusterRole that may only `list` pods, deployments, statefulsets, daemonsets, replicasets, jobs and cronjobs, its binding, a Secret (only when you set `harbor.username`), and, only when you set `podMonitor.enabled=true` and `prometheusRule.enabled=true` (both are off by default; they need the Prometheus Operator CRDs), a PodMonitor and a PrometheusRule. `/metrics` is served in any case.
