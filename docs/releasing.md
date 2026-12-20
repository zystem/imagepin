# Making a release

_Kind: how-to._ For a maintainer: either person with write access to the repository ([GOVERNANCE.md](../GOVERNANCE.md)). A release is a signed tag `vX.Y.Z` on `main`. The workflow [`release.yml`](../.github/workflows/release.yml) does the rest: the tests again, the image and the chart in `ghcr.io` (its job `build`), then the shared workflow [`release-program.yml` of zystem/ci](https://github.com/zystem/ci) (its job `release`): the signatures (keyless), the build provenance, the SBOM of the source, the checksums, the check of all of it, and the GitHub release. It needs no secret that a person holds: it signs with its own short-lived identity and publishes with the token of the run. What each step of the workflow checks is in [testing.md](testing.md#release).

**Run so far:** the owner made 0.1.0 to 0.2.4 with this workflow (the last on 2026-12-19); only the tag of 0.2.4 is signed, the steps of signing and of the SBOM ran first for it. The shared workflow of zystem/ci replaces the signing steps from 0.2.5 on and has **not been run** for imagepin yet: the first release made with it is its proof (the signer of every signature is then `zystem/ci/.github/workflows/release-program.yml`). A release made by the second maintainer has **not been run** yet; the first one is the check that the access is enough (see the end of this page).

## Before

1. `main` is green (the checks of its last run) and nothing open must go in. `git checkout main && git pull --ff-only`.
2. Choose the number ([Semantic Versioning](https://semver.org/): a fix or a change of documents only is the third number, a new feature the second, a break of compatibility the first, and while it is 0.x the second). Read what went in since the last tag: `git log vPREVIOUS..main --oneline`.

## The release pull request

3. A branch `release/X.Y.Z` from the up-to-date `main`.
4. Set the version in three places: `version` in `imagepin.nimble`, and `version` and `appVersion` (quoted) in `helm/imagepin/Chart.yaml`. Set every `--version` of the `helm` commands in `README.md` and `docs/install.md` to the new number.
5. In `CHANGELOG.md` add the section `## X.Y.Z - YYYY-MM-DD` above the last one. It becomes the release notes, and the release stops when it is missing or empty. Say what changed for a user; if the program did not change, say so.
6. Check what the workflow will check (`--branch ""` skips the checks of the tag, which does not exist yet):

   ```bash
   python3 -I tools/release.py check --tag vX.Y.Z --notes "$(mktemp)" --branch ""
   ```

   It prints `release: vX.Y.Z checked, notes in …` on success.
7. Commit with a sign-off (`git commit -s`; the check `dco` needs it), push, open the pull request, wait for all required checks, merge. A merged branch is deleted ([CONTRIBUTING.md](../CONTRIBUTING.md)).

## The tag

8. `git checkout main && git pull --ff-only`, then make a **signed, annotated** tag on the merge commit and check it:

   ```bash
   git tag -s -m "imagepin X.Y.Z" vX.Y.Z
   git cat-file tag vX.Y.Z | grep -c 'BEGIN SSH SIGNATURE'
   ```

   The second command prints `1`. A tag that is lightweight or has no signature makes the release stop at its first step (`tools/release.py check`). How to set up the signature is at the end of this page.
9. Push the tag: `git push origin vX.Y.Z`. It starts the workflow `release`. Do not move or delete a tag that was pushed: if something is wrong, fix `main` and make the next release.
10. Watch it: `gh run watch`. It runs the jobs of `ci.yml` first and publishes only if all of them pass.

## After

11. Check what was made, as a user would ([install.md](install.md#1-get-the-image)):
    - the release has the assets `imagepin-X.Y.Z.tgz`, `imagepin-X.Y.Z.tgz.intoto.jsonl`, `imagepin-vX.Y.Z.spdx.json` (the SBOM of the source; from 0.2.5 on), `SHA256SUMS` and `SHA256SUMS.sigstore.json`;
    - `cosign verify` of the image and of the chart passes (the commands are in [install.md](install.md#1-get-the-image));
    - `gh attestation verify oci://ghcr.io/zystem/imagepin:X.Y.Z --repo zystem/imagepin --signer-workflow zystem/ci/.github/workflows/release-program.yml` passes (the workflow ran it too);
    - the tag shows **Verified** on GitHub (`gh api repos/zystem/imagepin/git/tags/<sha of the tag> --jq .verification`: `"verified": true`).
12. Write what was run into [status.md](status.md) in a pull request, with the date and the run, and what was not run.

## If something is wrong

A release is not changed after it is made. Fix on `main` and release the next version; say in its CHANGELOG section what was wrong. A failed workflow run that did not publish can be run again from the same tag with `gh run rerun`; if it published part of the files, make the next version instead.

## Setting up the signature of a tag (once, for each maintainer)

```bash
git config --local gpg.format ssh
git config --local user.signingkey ~/.ssh/KEY.pub    # the public key; the private one is in ssh-agent or has no passphrase prompt
git config --local tag.gpgSign true
```

Add the public key to your GitHub account as a **signing key** (Settings → SSH and GPG keys → New SSH key → type "Signing Key"), so that the tag shows Verified. An authentication key is not enough: the same key must be added a second time with the type Signing Key.

## What the second maintainer needs, and what was not checked

- **Write access to the repository.** It is enough to push a tag; no ruleset covers tags. The ruleset of `main` still applies: a change goes through a pull request and the required checks.
- **No secret.** The workflow signs keylessly and publishes with the token of the run, whose permissions are set in `release.yml` for the jobs (`packages` write for `build`; `contents`, `packages`, `id-token`, `attestations` write for `release`).
- **The packages in `ghcr.io`** are the ones that the repository published; the workflow pushes new versions to them with the token of the run. Whether that works when the tag is pushed by the second maintainer is **not run**: it should, because the token is the repository's, not the person's, but the first release made by that person is the proof. If the push is refused, the package must be linked to the repository with write access for Actions (Packages → Package settings → Manage Actions access), which only the owner can do.
- **Settings, packages and the badge entry** stay with the owner ([GOVERNANCE.md](../GOVERNANCE.md)).
