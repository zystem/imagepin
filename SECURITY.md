# Security policy

## Report a vulnerability

Use GitHub's private report: <https://github.com/zystem/imagepin/security/advisories/new>
(the "Security" tab, "Report a vulnerability"). Please do not open a public issue for a vulnerability.

Say which version it is (`imagepin version` or the image tag), what you did, and what happened.
You get an answer in 7 days. A fix is released as a new version, and the advisory names it.

## Disclosure and publication

A report is answered within 7 days. A fix for a vulnerability of medium severity or higher is released within 60 days of the report (a critical one as soon as it can be made and tested); the reporter is asked to keep the report private until the fix is released. When it is released, a GitHub security advisory is published with the affected versions, the fixed version and the credit to the reporter (unless the reporter asks to stay unnamed). The advisories of the repository are the public record of the vulnerabilities that were found: <https://github.com/zystem/imagepin/security/advisories>. None has been reported so far.

## Supported versions

Only the latest release gets fixes: a version is supported from the day it is released until the next release is made, and then it gets no security updates any more. To be fixed, upgrade to the latest release (the chart value `image.tag` and the chart `--version` are the same number). What changed in each release, and what to read before an upgrade: [CHANGELOG.md](CHANGELOG.md).

## How findings are handled

- **A vulnerability in a dependency** (found by hand, by Scorecard or by a report): of critical or high severity, it is fixed within 14 days (an update, or a change of the code that does not use the faulty part); of medium severity, within 60 days. A release is **not** made while a known finding of medium severity or higher in a dependency is unfixed. A license that does not meet the OSI Open Source Definition is not accepted as a dependency.
- **A finding of analysis** (the compiler's warnings and the style check, the sanitizers in the tests and in fuzzing): any finding is mended in the same pull request or the next one; a crash found by fuzzing is a fault, mended with a regression test before the change is merged. No finding is switched off.

## Verify a release

The image and the chart are signed with Sigstore (keyless), see [docs/install.md](docs/install.md). Up to 0.2.4 the signer is `release.yml` of this repository; from the first release made with the shared workflow of zystem/ci on, the signer of the signatures and of the provenance is `zystem/ci/.github/workflows/release-program.yml` (the commands are in the same page; run for 0.2.5 on 2026-12-20).
