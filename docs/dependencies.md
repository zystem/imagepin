# Dependencies

_Kind: explanation._ How imagepin selects, obtains and tracks what it depends on.

## What they are

The list that a machine can read is [imagepin.nimble](../imagepin.nimble) (the `requires` lines); the build files of the container ([Dockerfile](../Dockerfile)) and the workflows name the rest.

| Dependency | What for | Pinned as |
|---|---|---|
| `yyjson` 1.0.1 | reading JSON (it holds the C library yyjson) | an exact version |
| `promlite` 0.3.4 | the metrics endpoint | an exact version |
| `nim-kubeclient` v0.5.3 | the Kubernetes API calls | a tag of the repository |
| `unittest2` 0.3.1 | the tests only | an exact version |
| the Nim standard library, OpenSSL (from the system) | HTTP, TLS | the Nim version of the builder image; the OpenSSL of the Alpine of the image |
| base images (`ghcr.io/zystem/nim`, `alpine`) | building and running | a digest |
| GitHub Actions | CI and release | a commit hash |

## How they are selected

A dependency is added only when writing the code ourselves would be longer and riskier (a JSON parser, a client of the Kubernetes API). It must be free software under a license that meets the OSI Open Source Definition, be maintained, and be small enough to read. `nim-kubeclient` and `promlite` are projects of the same owner, kept as libraries so that other services can use them. The standard library is used for everything else, including TLS.

## How they are obtained

`nimble install --depsOnly -y` fetches each package from its Git repository over HTTPS at the version in `imagepin.nimble`; a build in CI and in the Dockerfile does exactly this. Docker images are pulled by digest, and actions are fetched by commit hash.

## How they are tracked

- **Everything**: Renovate (configured by [renovate.json](../renovate.json), which extends the shared preset `github>zystem/renovatebot:nim`; it has no schedule of its own: the self-hosted Renovate decides when it runs and opens the pull requests at once, at most 5 at a time) opens pull requests for the actions (by commit hash, including the shared workflows of zystem/ci), the base images of the Dockerfile and of CI (by digest) and the four Nim packages of `imagepin.nimble` (`yyjson`, `promlite`, `unittest2`, and `nim-kubeclient` by tag; Renovate has no manager for nimble, so regular expressions of the shared preset read those lines; a minimum (`>=`) is not touched). The version of Nim itself (`ghcr.io/zystem/nim`) is the one exception: only its digest is refreshed, and the version is moved by hand with `ci.yml` and the name of the required check, so that they never differ. Seen on 2026-12-22: the own patterns that this repository had before opened a pull request for `yyjson` (46) and one for an image digest (45). Not run: Renovate with the shared preset (the patterns of the preset were tested on the real `imagepin.nimble` with a script, not by Renovate), and the preset's rules for the Nim version do not fit this repository (they read `nim-version:` and `ARG NIM_VERSION=`).
- **Nim packages, as a second look**: when a release is made, the version in use is compared with the latest one, and the CHANGELOG and the issues of the package are read for security fixes.
- **Known vulnerabilities**: the weekly Scorecard run checks the repository for known vulnerabilities in the dependencies that it can read. A release is not made with a known unfixed vulnerability of medium or higher severity in a dependency ([SECURITY.md](../SECURITY.md)).
- **Update**: a new version is taken by changing the line in `imagepin.nimble`; `nimble test` and the fuzz targets run on the pull request.
