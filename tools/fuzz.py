#!/usr/bin/env python3
"""Builds and runs the fuzz targets of tests/fuzz (libFuzzer through C with clang).

  fuzz.py build [--out DIR]                 build every target into DIR (default build/fuzz)
  fuzz.py run [--build] [--seconds N] [--junit FILE]  replay the corpus and the saved crashes, then fuzz N seconds
                                            (N = 0: replay only)

The verdict is JUnit XML (one testcase per target); the exit code is 1 when a
target crashed or did not run. Crashing inputs are kept in DIR/found.
"""
import argparse
import os
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
FUZZ = ROOT / "tests" / "fuzz"
SANITIZE = "address,undefined"


def targets():
    return sorted(p.stem.removeprefix("fuzz_") for p in FUZZ.glob("fuzz_*.nim"))


def sanitizer_flags():
    """Inside ClusterFuzzLite (`compile` sets CFLAGS for the sanitizer of this build and
    LIB_FUZZING_ENGINE) use what it gives; by hand build with address and undefined."""
    cflags, engine = os.environ.get("CFLAGS"), os.environ.get("LIB_FUZZING_ENGINE")
    # The image sets both variables always, the engine as a path of a file that
    # does not exist. Inside `compile` the engine is a flag (-fsanitize=fuzzer) or an existing file.
    if cflags and engine and (engine.startswith("-") or Path(engine).is_file()):
        return ["--passC:-D_DEFAULT_SOURCE " + cflags,
                "--passL:" + cflags + " " + engine + " -stdlib=libc++", "--clang.linkerexe:clang++"]
    return ["--passC:-D_DEFAULT_SOURCE -fsanitize=fuzzer-no-link," + SANITIZE + " -g",
            "--passL:-fsanitize=fuzzer," + SANITIZE]


def seed_zip(out, name):
    """fuzz_<target>_seed_corpus.zip next to the binary: ClusterFuzzLite starts from it."""
    with zipfile.ZipFile(out / ("fuzz_" + name + "_seed_corpus.zip"), "w") as z:
        for f in sorted((FUZZ / "corpus" / name).glob("*")):
            z.write(f, f.name)


def build(out):
    out.mkdir(parents=True, exist_ok=True)
    failed = 0
    for name in targets():
        seed_zip(out, name)
        cmd = ["nim", "c", "--cc:clang", "-d:release", "-d:useMalloc", "-d:ssl", "--threads:on",
               "--noMain:on", "--mm:orc", "--path:" + str(ROOT / "src")] + sanitizer_flags() + [
               "--nimcache:" + str(ROOT / "build" / "fuzz-cache" / name), "--hints:off", "--warnings:off",
               "--out:" + str(out / ("fuzz_" + name)), str(FUZZ / ("fuzz_" + name + ".nim"))]
        print("build", name, flush=True)
        if subprocess.run(cmd, cwd=ROOT).returncode != 0:
            failed += 1
    return 1 if failed else 0


def run_target(out, name, seconds):
    exe = out / ("fuzz_" + name)
    if not exe.is_file():
        return "error", "not built: " + str(exe), 0.0
    corpus = FUZZ / "corpus" / name
    crashes = FUZZ / "crashes" / name
    found = out / "found" / name
    live = out / "corpus" / name          # what the run learns; kept as an artifact
    for d in (corpus, crashes, found, live):
        d.mkdir(parents=True, exist_ok=True)
    start = time.monotonic()
    # libFuzzer: -max_total_time=0 is no limit, so a replay uses -runs=0
    limit = "-runs=0" if seconds == 0 else "-max_total_time=%d" % seconds
    # the saved crashes are single files given as inputs: libFuzzer replays them first
    inputs = [str(live), str(corpus)] + [str(f) for f in sorted(crashes.iterdir())]
    r = subprocess.run([str(exe), limit, "-timeout=20", "-rss_limit_mb=2048",
                        "-artifact_prefix=" + str(found) + "/"] + inputs,
                       capture_output=True, text=True)
    took = time.monotonic() - start
    if r.returncode != 0 or any(found.iterdir()):
        return "failure", "exit %d, inputs in %s\n%s" % (r.returncode, found, r.stderr[-3000:]), took
    return None, "", took


def run(out, seconds, junit):
    names = targets()
    suite = ET.Element("testsuite", name="fuzz")
    bad = 0
    for name in names:
        kind, text, took = run_target(out, name, seconds)
        case = ET.SubElement(suite, "testcase", classname="fuzz", name=name, time="%.1f" % took)
        if kind:
            bad += 1
            ET.SubElement(case, kind, message=kind).text = text
        print("fuzz", name, kind or "ok", "%.0fs" % took, flush=True)
    suite.set("tests", str(len(names)))
    suite.set("failures", str(bad))
    if junit:
        Path(junit).parent.mkdir(parents=True, exist_ok=True)
        root = ET.Element("testsuites")
        root.append(suite)
        ET.ElementTree(root).write(junit, encoding="utf-8", xml_declaration=True)
    return 1 if bad else 0


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build")
    b.add_argument("--out", default=str(ROOT / "build" / "fuzz"))
    r = sub.add_parser("run")
    r.add_argument("--out", default=str(ROOT / "build" / "fuzz"))
    r.add_argument("--seconds", type=int, default=60)
    r.add_argument("--junit")
    r.add_argument("--build", action="store_true", help="build the targets first")
    a = ap.parse_args(argv)
    out = Path(a.out)
    if a.cmd == "build":
        return build(out)
    if a.build and build(out) != 0:
        return 1
    return run(out, a.seconds, a.junit)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
