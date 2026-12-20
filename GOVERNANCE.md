# Governance

imagepin is a small project with one maintainer. This file says how it is run, so that a contributor knows what to expect and a user knows what the controls are. It also says what is **not** in place: with one maintainer the project has a bus factor of 1.

## Members and roles

| Member | Role | Access to sensitive resources |
|---|---|---|
| `zystem` (the owner of the repository) | maintainer: decides, reviews and merges, makes releases, answers security reports, holds the settings of the repository (the ruleset of `main`, the security settings, Dependabot), the container package and the chart package in `ghcr.io`, and the badge entry | admin of the repository and of its settings and packages; the release workflow has no long-lived secret: it signs with its own identity (keyless) and publishes with the token of the run |
| `Juliesergienko` (invited on 2026-12-17; the invitation is no longer open and the person is a collaborator with `write`, seen on 2026-12-20) | second maintainer: reviews and merges pull requests, can push a release tag ([docs/releasing.md](docs/releasing.md)) | write access to the repository (a push of branches, of pull requests and of tags; the ruleset of `main` still applies to everyone). No access to the settings, to the packages in `ghcr.io` or to the badge entry |
| contributors | anyone who sends a pull request or an issue | none |

This is the complete list of members with access to sensitive resources; it is changed in this file when a permission is granted or removed.

## How the project is run

- **Decisions** are made by the maintainer, in the open: in issues and pull requests, with the reasons in the commit message or in `docs/`.
- **Contributions** come as pull requests and follow [CONTRIBUTING.md](CONTRIBUTING.md).
- **Escalated permissions** (write access to the repository, the right to publish releases or packages, access to the settings) are given only to a person who has contributed accepted changes over time, whose identity is known to the owner, who uses two-factor authentication (GitHub requires it of anyone who contributes code), and who has been reviewed by the owner before the permission is granted. The write access of the second maintainer was offered on 2026-12-17 as the owner's own decision, before such a record exists; the access to the settings and to the packages is given only when the rule above is met.
- **Releases** are made by the release workflow when a maintainer pushes a tag `vX.Y.Z` ([docs/testing.md](docs/testing.md#release)): it runs the tests, builds the image and the chart, signs them, makes the build provenance and checks it, and publishes.
- **Review of changes**: every change to `main` is a pull request that the automatic checks gate (tests, style, fuzzing, DCO). A review by a second person is **not** enforced: there is no second person, and a rule that demands one would stop every change. The ruleset of `main` therefore asks for no approvals.
- **Security reports** go as in [SECURITY.md](SECURITY.md).

## Secrets and credentials

The project keeps **no long-lived secret**. The rules, so that it stays so:

- No secret, key or password is put in the repository, in an issue or in a log. Secret scanning and push protection are on for the repository; the tests use values made at run time (`tests/e2e/run.py` writes a fake login file) and never a real credential.
- The release workflow signs with its own short-lived identity (Sigstore, keyless) and publishes with the token of the run (`GITHUB_TOKEN`, valid for that run only); each job has the least permissions that it needs.
- The Harbor login of a deployment is the operator's, not the project's: the chart takes it from an image pull secret that the operator makes, and imagepin reads it again each cycle, so a rotated login is followed without a restart ([security.md](docs/security.md)). Rotate it in Harbor and in the secret, not in the repository.
- If a credential of the project is ever exposed, it is revoked first, then replaced, and the change is written in the CHANGELOG.

## If one maintainer cannot go on

The project must be able to create and close issues, accept changes and release a version within a week of the loss of either maintainer. What each task needs, and who can do it (`zystem` and `Juliesergienko` both have write access; seen with `gh api repos/zystem/imagepin/collaborators` on 2026-12-20):

| Task | What it needs | Who can do it |
|---|---|---|
| create and close issues, label and answer | write access | either |
| review and merge a pull request | write access; the checks pass (the ruleset on `main`) | either |
| make a release | write access to push a signed tag; the steps in [docs/releasing.md](docs/releasing.md); the workflow `release.yml` builds, and the shared workflow of zystem/ci signs the files with its own identity and publishes with the token of the run | either; the tag is signed with the key of whoever makes it. **Not run:** a release made by the second maintainer (see [docs/releasing.md](docs/releasing.md#what-the-second-maintainer-needs-and-what-was-not-checked)) |
| update the dependencies | Dependabot opens the pull requests; merge them | either |
| change the settings of the repository, the rulesets, the security settings, the packages, give or take access | admin | the owner only (a personal repository has no role between write and owner) |
| read private vulnerability reports | admin or security manager | the owner only; see [SECURITY.md](SECURITY.md) |

Nothing else is needed: the CI keeps no secret that a person could lose, the project has no domain name, and the license (MIT) lets anyone who has the repository carry on. If the **owner** is the one who cannot go on, the second maintainer carries on with write access as above; taking over the settings, the packages and the badge entry needs the owner's account to be handed over or the repository to be transferred.

The **bus factor** is still 1 in the sense of who writes the code: nearly all of it is written by one person. That is written here on purpose; the second maintainer is a way to keep the project going, not yet a second author.
