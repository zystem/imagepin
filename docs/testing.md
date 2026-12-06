# Testing

_Kind: how-to._

| What | Command | Needs |
|---|---|---|
| 51 tests in 6 programs, JUnit XML in `build/test-results/` (it builds the binary and runs the try-it of the README too) | `nimble test` | Nim, nimble, python3, curl |
| fake-cluster run (the try-it of the README) | `nimble buildPinner && tests/e2e/run.sh` | python3, curl |
| alert rules: `promtool` checks the rendered rules and fires them on made-up series | `nimble testAlerts` | helm, promtool, PyYAML |
| chart | `helm lint helm/imagepin --set clusterName=x --set harbor.apiUrl=https://h/api/v2.0` | helm |

The unit tests put fakes behind the `Requester` type (`tests/fakes.nim`): a Kubernetes API and a Harbor in memory. A test program writes one XML file in the JUnit format; read the XML, not the console, to decide whether a run was good. The exit code is the verdict too, and a missing or unclosed XML file is a failure.

`tests/t_docs.nim` fails when a setting, a metric or an alert has no line in its page.

A new setting, metric or alert needs its line in [reference.md](reference.md) (and [troubleshooting.md](troubleshooting.md) for an alert) in the same change.

Ports that the e2e script chooses are below 32768, the start of the kernel's own range.
