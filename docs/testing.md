# Testing

_Kind: how-to._

| What | Command | Needs |
|---|---|---|
| 51 tests in 6 programs, JUnit XML in `build/test-results/` (it builds the binary and runs the try-it of the README too) | `nimble test` | Nim, nimble, python3 |
| fake-cluster run (the try-it of the README); `--junit FILE` also writes JUnit XML | `nimble buildPinner && python3 tests/e2e/run.py` | python3 |
| imagepin against a real Harbor: pins, the answers of Harbor, and a real retention run; it makes and removes a project and a robot in that Harbor, **use a test Harbor** | `python3 tests/harbor/run.py` (`--junit FILE`) | a Harbor (admin password in `HARBOR_PASSWORD`), `crane`, `build/imagepin` (nothing is pulled from outside: the images and the multi-arch indexes are made in that Harbor) |
| alert rules: `promtool` checks the rendered rules and fires them on made-up series; a missing tool stops the run with exit code 2 and names it | `nimble testAlerts` (`python3 tests/alerts/run.py`) | helm, promtool, PyYAML |
| chart | `helm lint helm/imagepin --set clusterName=x --set harbor.apiUrl=https://h/api/v2.0` | helm |

The unit tests put fakes behind the `Requester` type (`tests/fakes.nim`): a Kubernetes API and a Harbor in memory. A test program writes one XML file in the JUnit format; read the XML, not the console, to decide whether a run was good. The exit code is the verdict too, and a missing or unclosed XML file is a failure.

`tests/t_docs.nim` fails when a setting, a metric or an alert has no line in its page.

A new setting, metric or alert needs its line in [reference.md](reference.md) (and [troubleshooting.md](troubleshooting.md) for an alert) in the same change.

The scripts in `tests/` are Python (no bash). Ports that the e2e script chooses are below 32768, the start of the kernel's own range.

## CI

`.github/workflows/ci.yml` runs on every push to `main` and every pull request, with a time limit of 15 minutes per job:

| Job | Does |
|---|---|
| `test` | on Nim 2.4.2 and on 2.2.12 (the floor), in `ghcr.io/zystem/nim` images (from [nim-alpine](https://github.com/zystem/nim-alpine), pinned by digest; the Dockerfile builds with the 2.4.2 one): `nimble test`, then `tools/junit_check.py`, which reads the XML and fails on a missing or unclosed result file; the XML is kept as an artifact |
| `chart` | `helm lint`, and the rule tests of the alerts (`tests/alerts/run.py`, results read from its XML) with promtool 3.13.6 (downloaded, and checked against a pinned sha256) |
| `image` | `docker build`, and the image must stop with exit code 2 when it starts without settings |

`test` also runs `tools/test_release.py` (the tests of `tools/release.py`, results read from their XML).

## Release

`.github/workflows/release.yml` runs when a tag `vX.Y.Z` is pushed:

1. all jobs of `ci.yml` (it is called as a reusable workflow);
2. `tools/release.py check`: the tag is on `main`, its version equals the one in `imagepin.nimble` and the `version` and `appVersion` of `helm/imagepin/Chart.yaml`, and `CHANGELOG.md` has a section `## X.Y.Z - date`, which becomes the release notes;
3. the image `ghcr.io/zystem/imagepin:X.Y.Z` (linux/amd64, with SBOM and provenance), which must stop with exit code 2 without settings;
4. the chart `oci://ghcr.io/zystem/charts/imagepin` (`tools/release.py chart`);
5. keyless Sigstore signatures of the image and the chart, a build provenance attestation of the image, a signed `SHA256SUMS` of the chart package;
6. a GitHub release with the chart package and the checksums.

To release: raise the version in `imagepin.nimble` and `Chart.yaml`, add the CHANGELOG section, merge, then tag the merge commit on `main` and push the tag. Run on GitHub for 0.1.0 on 2026-12-10, and for later versions as the status page says (see [status](status.md)).

`scorecard.yml` runs the OpenSSF Scorecard. The actions are pinned by commit.
