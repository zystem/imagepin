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

## Static analysis

Nim compiles the program to C, and `tools/analyze.py` runs the Clang Static Analyzer (`clang --analyze`, free software) over the C of the eight modules of this project, with the default checkers (`core`, `unix`, `security`, `deadcode`). A report that no entry of [tools/analyze-known.json](../tools/analyze-known.json) matches fails the run. The tool writes the verdict as JUnit XML, read from the analyzer's plist and never from its console text; `tools/test_analyze.py` proves that it reports a leak, a null dereference and a use after free in C that has them.

```bash
python3 -I tools/analyze.py --out build/analyze/work --junit build/analyze/analyze.xml
```

What was read, on 2026-12-17 (Nim 2.4.2, clang 20.1.8 in the Alpine image of CI and clang 18.1.3 on Ubuntu): the first run gave 8 reports in standard-library code that Nim instantiates and in two generated functions. All 8 were read and are judged not to be faults, each with its reason in the list: Nim keeps the data pointer of an empty sequence nil and its length 0, and the analyzer does not know that the two go together; a `case` over every value of an enum has an unreachable `default`. An entry that no report matches any more also fails the run, so the list cannot grow stale. Two entries (`memcmp` with a nil pointer and the size 0) are reported only with the glibc headers and are marked `optional`; CI uses Alpine (musl), where they are absent. One kind of report is dropped and counted: dead stores into the temporaries that Nim makes (196 in the run); it is no fault of the program. The weak point: the analyzer sees the generated C and not the Nim source, so a report names a C line; the libraries (`nim-kubeclient`, `yyjson`, `promlite`, `bearssl`) are not analyzed here.

## Coverage and a repeatable build

`tools/coverage.py` builds each unit test (`t_imageref`, `t_kube`, `t_harbor`, `t_pullsecret`, `t_pinner`) with `--debugger:native` and gcc's `--coverage`, runs it, and reads `gcov --json-format`, which gives the lines of the **Nim** source (not of the generated C). A line is covered when any test ran it. The run fails when the share of the lines of `src/` is below 80% (`--min`), or when a file has no line that ran; the verdict is JUnit XML.

```bash
python3 -I tools/coverage.py --out build-results/coverage/work --min 80 --junit build-results/coverage/coverage.xml
```

Run on 2026-12-17: 96.1% on Ubuntu (Nim 2.4.0, gcc 13) and 95.6% in the Alpine image of CI (Nim 2.4.2); every file is between 89% and 98%. What it does not count: `src/imagepin.nim` (the entry point, 143 lines) is not built by the unit tests, only by the end-to-end test (`tests/e2e/run.py`), which is not measured; so the number is the coverage of the modules in `src/imagepin/`. Statement coverage only: branch coverage is not measured.

`tools/repro.py` builds `build/imagepin` twice with `nimble buildPinner` from a clean `build/` and fails when the two SHA-256 differ. Result on 2026-12-17: the same hash (`24fcb29b…` on Ubuntu, `bfdefee7…` in Alpine). The limit: the **directory of the source is part of the input**. Nim puts a hash of the module path into the names of its type-info symbols, so two copies of the tree in different directories gave two different files. The Dockerfile builds in `/src` and CI in one fixed directory, so the image is repeatable; a build in another directory is another file. The build honors `CC`, `CFLAGS` and `LDFLAGS` from the environment (`nimble buildPinner`; with `CFLAGS=-g` the binary keeps its debug information), checked with gcc; with `CC=clang` bearssl needs `-D_DEFAULT_SOURCE` in `CFLAGS` (the fuzz build adds it).

## Fuzzing

Four targets in `tests/fuzz` read what imagepin does not control. Each calls the entry point the program calls and, where one exists, checks an invariant:

| Target | Input | What is checked |
|---|---|---|
| `fuzz_imageref` | an image reference | a reference that parses renders back and parses again to the same value; only `ValueError` is raised |
| `fuzz_pullsecret` | the `.dockerconfigjson` file | a login that is found is `Basic <base64>`; only a parse error is raised |
| `fuzz_kube` | a Kubernetes object (JSON) | for every source and every `since`, an image has a `where` of the form `namespace/name`; nothing else is raised |
| `fuzz_harbor` | the body of a 200 answer of Harbor | the four readers raise only `HarborError` |

The targets are built through C with clang and libFuzzer (`-fsanitize=fuzzer,address,undefined`), not gcc. The seed corpus is in `tests/fuzz/corpus/<target>`; an input that crashed goes to `tests/fuzz/crashes/<target>` and is replayed on every run.

```bash
python3 -I tools/fuzz.py --seconds 240 --corpus build/fuzz-run/corpus --crashes build/fuzz-run/crashes --cache build/fuzz-run/cache --junit build/fuzz-run/fuzz.xml
```

This is the one entry point that every runner calls (CI on a pull request, and the weekly long run on CiNim). It builds the four targets itself, divides the seconds among them, and prints one line for each target (`fuzz harbor ok 11s requested=10 execs=147666 corpus_files=1037`). The folder of `--corpus` outlives the run: `<target>/` is seeded from `tests/fuzz/corpus/<target>` when empty and merged (libFuzzer `-merge=1`) at the end. A failing input is written to `<target>/` of `--crashes`. The verdict is JUnit XML with one case for each target and the properties `seconds_requested`, `seconds_measured`, `execs` and `corpus_files`. The exit code is 0 only when no target failed and each one measured at least 90% of its seconds; with `--seconds 0` it only replays the corpus and the saved crashes. It stops before the build when `vm.mmap_rnd_bits` is above 28, and says so when it cannot read the value. With `--cache DIR` (the runner gives one; it may be wiped at any time and only makes the next run slower) the Nim packages (`NIMBLE_DIR`) and the compiler caches go into it, never into the corpus. Run on 2026-12-20 with an empty cache: the packages were fetched into it (37 MiB with the caches) and the four targets built and ran. `tools/test_fuzz.py` tests the parts that need no compiler. In CI, [cflite_pr.yml](../.github/workflows/cflite_pr.yml) runs ClusterFuzzLite for 5 minutes on a pull request and a replay with the JUnit file (the same script, `--seconds 0`); [cflite_batch.yml](../.github/workflows/cflite_batch.yml) is a 4-hour run that is started by hand (it has no schedule since 2026-12-22). The weekly long run, with the corpus kept on the worker's volume, is the CiNim trigger `fuzz-imagepin-weekly`, which calls `tools/fuzz.py` (CiNim run on 2026-12-26: 4 targets of 900 s each, measured about 901 s, no failure, no crash, corpus restored 17463 files and saved 18898 files, reported by the CiNim session; a second weekly run: not run). Buildbot ran it before, with one run through the contract that passed (4 targets, about 901 s each); it was removed on 2026-12-27 and its corpus was moved to CiNim. The weak point: the Harbor target feeds one body to every reader, so it does not check the logic of paging.

Run on 2026-12-16 on a laptop with clang 18.1.3 and Nim 2.4.0: 60 seconds for each of the four targets, no crash. The first run found one fault (a Harbor answer that starts with `{` or `[` but is cut raised `JsonReadError`, not `HarborError`); it is mended, with a test in `tests/t_harbor.nim`. The two workflows of ClusterFuzzLite were not run yet; the image of `.clusterfuzzlite` was built and its `build.sh` was run in Docker.

## CI

`.github/workflows/ci.yml` runs on every push to `main` and every pull request, with a time limit of 15 minutes per job:

| Job | Does |
|---|---|
| `test` | on Nim 2.4.4 and on 2.2.12 (the floor), in `ghcr.io/zystem/nim` images (from [nim-alpine](https://github.com/zystem/nim-alpine), pinned by digest; the Dockerfile builds with the 2.4.4 one): `nimble test`, then `tools/junit_check.py`, which reads the XML and fails on a missing or unclosed result file; the XML is kept as an artifact |
| `chart` | `helm lint`, and the rule tests of the alerts (`tests/alerts/run.py`, results read from its XML) with promtool 3.13.6 (downloaded, and checked against a pinned sha256) |
| `analyze` | the static analysis above, in the same image as `test` with `clang`; the XML is kept as an artifact |
| `nim-analyzer` | [nim-analyzer](https://github.com/zystem/nim-analyzer) on `src/imagepin.nim` (a shared workflow of zystem/ci, the file [nim_analyzer.yml](../.github/workflows/nim_analyzer.yml); the packages come from `tools/analyzer_deps.py`, which runs `nimble install --depsOnly` in the Nim image of the Dockerfile). The SARIF goes to code scanning and the JUnit XML is kept as an artifact. A finding is mended in the code. Run here on 2026-12-29 with 0.3.2: 15 cases, 0 failed, one note (NA006, a path from `HARBOR_DOCKERCONFIG`); the check is not yet required by the rules of `main` |
| `coverage` | the statement coverage of the unit tests (at least 80%) and the repeatable build, in the same image as `test`; the XML is kept as an artifact |
| `image` | `docker build`, and the image must stop with exit code 2 when it starts without settings |

`test` also runs `tools/test_release.py` (the tests of `tools/release.py`, results read from their XML).

## Release

`.github/workflows/release.yml` runs when a tag `vX.Y.Z` is pushed:

1. all jobs of `ci.yml` (it is called as a reusable workflow);
2. `tools/release.py check`: the tag is annotated and signed (SSH or PGP; the check sees that a signature is there, GitHub verifies it and shows Verified when the key is registered in the account of the signer), the tag is on `main`, its version equals the one in `imagepin.nimble` and the `version` and `appVersion` of `helm/imagepin/Chart.yaml`, and `CHANGELOG.md` has a section `## X.Y.Z - date`, which becomes the release notes;
3. the image `ghcr.io/zystem/imagepin:X.Y.Z` (linux/amd64, with SBOM and provenance of the build), which must stop with exit code 2 without settings;
4. the chart `oci://ghcr.io/zystem/charts/imagepin` (`tools/release.py chart`), and the chart package as a build artifact (steps 1 to 4 are the job `build`);
5. the job `release` calls the shared workflow `release-program.yml` of [zystem/ci](https://github.com/zystem/ci) (pinned by commit): keyless Sigstore signatures and a provenance attestation of the image and of the chart, a provenance attestation of the chart package (the bundle is the asset `imagepin-X.Y.Z.tgz.intoto.jsonl`), an SPDX SBOM of the source with its attestation, a signed `SHA256SUMS` (`SHA256SUMS.sigstore.json`), a check of all of it with `gh attestation verify` and `cosign verify`, which stops the release, and the GitHub release with the notes from `CHANGELOG.md` and the two digests. It also checks that the tag is on the default branch and the tree is clean. Before 0.2.5 these steps were in this repository (the SBOM was the one of the image); the shared workflow ran for imagepin for the first time on 2026-12-20, for 0.2.5 (see [status.md](status.md)).

The steps of a person who makes a release are in [releasing.md](releasing.md). Run on GitHub for 0.1.0 on 2026-12-10, and for later versions as the status page says (see [status](status.md)).

`scorecard.yml` runs the OpenSSF Scorecard. The actions are pinned by commit.
