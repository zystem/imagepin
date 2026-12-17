# Dependencies

_Kind: explanation._ How imagepin selects, obtains and tracks what it depends on.

## What they are

The list that a machine can read is [imagepin.nimble](../imagepin.nimble) (the `requires` lines); the build files of the container ([Dockerfile](../Dockerfile)) and the workflows name the rest.

| Dependency | What for | Pinned as |
|---|---|---|
| `yyjson` 1.0.0 | reading JSON (it holds the C library yyjson) | an exact version |
| `promlite` 0.2.0 | the metrics endpoint | an exact version |
| `nim-kubeclient` v0.2.0 | the Kubernetes API calls | a tag of the repository |
| `unittest2` 0.3.0 | the tests only | an exact version |
| the Nim standard library, OpenSSL (from the system) | HTTP, TLS | the Nim version of the builder image; the OpenSSL of the Alpine of the image |
| base images (`ghcr.io/zystem/nim`, `alpine`) | building and running | a digest |
| GitHub Actions | CI and release | a commit hash |

## How they are selected

A dependency is added only when writing the code ourselves would be longer and riskier (a JSON parser, a client of the Kubernetes API). It must be free software under a license that meets the OSI Open Source Definition, be maintained, and be small enough to read. `nim-kubeclient` and `promlite` are projects of the same owner, kept as libraries so that other services can use them. The standard library is used for everything else, including TLS.

## How they are obtained

`nimble install --depsOnly -y` fetches each package from its Git repository over HTTPS at the version in `imagepin.nimble`; a build in CI and in the Dockerfile does exactly this. Docker images are pulled by digest, and actions are fetched by commit hash.

## How they are tracked

- **Images and actions**: Dependabot opens a pull request every week ([dependabot.yml](../.github/dependabot.yml)).
- **Nim packages**: Dependabot does not read nimble. They are looked at by hand when a release is made: the version in use is compared with the latest one, and the CHANGELOG and the issues of the package are read for security fixes. This is a known weakness ([security.md](security.md)).
- **Known vulnerabilities**: the weekly Scorecard run checks the repository for known vulnerabilities in the dependencies that it can read. A release is not made with a known unfixed vulnerability of medium or higher severity in a dependency ([SECURITY.md](../SECURITY.md)).
- **Update**: a new version is taken by changing the line in `imagepin.nimble`; `nimble test` and the fuzz targets run on the pull request.
