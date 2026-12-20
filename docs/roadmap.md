# Roadmap

_Kind: explanation._ What imagepin intends to do and not to do in the next year (to 2027-12), as of 2026-12-17. It is a plan of one maintainer, not a promise.

## What is planned

- **A second maintainer who has made a release**, so that the project does not depend on one person ([GOVERNANCE.md](../GOVERNANCE.md)). A person was invited with write access on 2026-12-17 and has it (seen on 2026-12-20). Not done until that person has made a release by [releasing.md](releasing.md): the access to the packages in `ghcr.io` is not proven.
- **Checks that were not run** ([status.md](status.md)): a run against Harbor over HTTPS, `cosign verify-attestation` of the provenance of the image, and a long fuzz run started by hand (`cflite_batch.yml`).
- **Stay current** with the Nim versions that the project supports (2.4 and the floor 2.2), and with Kubernetes and Harbor releases: a change of an API that imagepin reads is a fix, with a test.
- **More fuzz targets** when a new parser of input is added; each parser of input that imagepin does not control has one.
- **Coverage of the tests**: statement coverage of the unit tests is measured and held at 80% or more ([testing.md](testing.md#coverage-and-a-repeatable-build)). Next: the branch coverage, and the entry point `src/imagepin.nim`, which only the end-to-end test runs.

## What is not planned

- **Restoring an image from a node into Harbor.** imagepin only keeps what is already in Harbor and counts what is missing (decision of 2026-12-07).
- **Reading history.** Old ReplicaSets and ended Jobs and Pods are not read (see [how-it-works.md](how-it-works.md)).
- **Reading Secrets.** The login of Harbor comes from a file that the kubelet mounts; imagepin has no right to read Secrets.
- **Its own cryptography.** TLS comes from the standard library of Nim and the system's CA certificates.
- **Registries other than Harbor.** The tag API is the API of Harbor.
