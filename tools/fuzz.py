#!/usr/bin/env python3
"""Builds and runs the fuzz targets of tests/fuzz (libFuzzer through C with clang).

  fuzz.py --seconds N --corpus DIR --crashes DIR [--cache DIR] --junit FILE
      The one entry point, the same in every repository: builds the targets, divides N seconds among
      them and fuzzes. DIR/<target>/ of --corpus is the corpus that outlives the run: it is seeded from
      tests/fuzz/corpus/<target> when empty and merged (libFuzzer -merge=1) at the end. A failing input
      is written to DIR/<target>/ of --crashes. The saved crashes and the regression corpus of the
      repository (tests/fuzz/crashes, tests/fuzz/corpus) are replayed first. N = 0 only replays.
      The JUnit file has one case per target with the properties seconds_requested, seconds_measured,
      execs and corpus_files. Exit code 0 only when no target failed and each one measured at least
      90 % of its seconds. With --cache DIR the Nim packages (NIMBLE_DIR) and the compiler caches live in
      DIR, which may be wiped at any time and only makes the next run slower, never in the corpus. The Nim packages are fetched first (nimble install --depsOnly; --no-install-deps
      skips it); the fuzzing needs no network and no token. Before the build it stops when vm.mmap_rnd_bits is above 28.
  fuzz.py build [--out DIR]
      Builds every target into DIR (default build/fuzz); ClusterFuzzLite calls it (.clusterfuzzlite/build.sh).
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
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


def tool_env(cache):
    """The environment of nimble and of the Nim compiler: with a cache folder the packages are fetched into it."""
    env = dict(os.environ)
    if cache is not None:
        env["NIMBLE_DIR"] = str(Path(cache) / "nimble")
    return env


def build(out, cache=None):
    out.mkdir(parents=True, exist_ok=True)
    failed = 0
    for name in targets():
        seed_zip(out, name)
        cmd = ["nim", "c", "--cc:clang", "-d:release", "-d:useMalloc", "-d:ssl", "--threads:on",
               "--noMain:on", "--mm:orc", "--path:" + str(ROOT / "src")] + sanitizer_flags() + [
               "--nimcache:" + str((Path(cache) if cache is not None else out) / "nimcache" / name), "--hints:off", "--warnings:off",
               "--out:" + str(out / ("fuzz_" + name)), str(FUZZ / ("fuzz_" + name + ".nim"))]
        print("build", name, flush=True)
        if subprocess.run(cmd, cwd=ROOT, env=tool_env(cache)).returncode != 0:
            failed += 1
    return 1 if failed else 0


MIN_SHARE = 0.9          # a target must measure at least this part of its seconds
MAX_MMAP_RND_BITS = 28   # an ASan binary of an old libasan crashes at start above this


def mmap_rnd_bits(path="/proc/sys/vm/mmap_rnd_bits"):
    """The value of vm.mmap_rnd_bits, or None when it cannot be read (it may be readable by root only)."""
    try:
        return int(Path(path).read_text())
    except (OSError, ValueError):
        return None


def seed_corpus(name, live):
    """Copies the seed corpus of the repository into the folder of the target when that is empty."""
    live.mkdir(parents=True, exist_ok=True)
    if any(live.iterdir()):
        return 0
    n = 0
    for f in sorted((FUZZ / "corpus" / name).glob("*")):
        if f.is_file():
            shutil.copy2(f, live / f.name)
            n += 1
    return n


def final_stat(stderr, key):
    """A number from the `stat::KEY: N` lines that libFuzzer prints with -print_final_stats=1."""
    m = re.search(r"^stat::%s:\s*(\d+)" % re.escape(key), stderr, re.M)
    return int(m.group(1)) if m else 0


def files_in(d):
    return sorted(f for f in d.iterdir() if f.is_file()) if d.is_dir() else []


def merge_corpus(exe, live):
    """Merges the corpus so that it does not grow without end: the inputs that add coverage are kept.
    Returns an error text, or "" (the corpus is left as it was when the merge fails)."""
    with tempfile.TemporaryDirectory(dir=live.parent) as tmp:
        keep = Path(tmp)
        r = subprocess.run([str(exe), "-merge=1", str(keep), str(live)], capture_output=True, text=True)
        if r.returncode != 0 or not any(keep.iterdir()):
            return "merge failed with exit code %d: %s" % (r.returncode, r.stderr[-500:])
        for f in files_in(live):
            f.unlink()
        for f in files_in(keep):
            shutil.move(str(f), str(live / f.name))
    return ""


def run_target(out, name, seconds, corpus, crashes):
    """Fuzzes one target; returns a dict with kind (None, "failure" or "error"), text and the measures."""
    exe = out / ("fuzz_" + name)
    res = {"kind": None, "text": "", "measured": 0.0, "execs": 0, "corpus_files": 0}
    if not exe.is_file():
        res.update(kind="error", text="not built: " + str(exe))
        return res
    live, found = corpus / name, crashes / name
    seed_corpus(name, live)
    found.mkdir(parents=True, exist_ok=True)
    before = {f.name for f in files_in(found)}
    # libFuzzer: -max_total_time=0 is no limit, so a replay uses -runs=0
    limit = "-runs=0" if seconds == 0 else "-max_total_time=%d" % seconds
    # the saved crashes are single files given as inputs: libFuzzer replays them first; the first folder is the live corpus
    saved = [str(f) for f in files_in(FUZZ / "crashes" / name)]
    start = time.monotonic()
    r = subprocess.run([str(exe), limit, "-timeout=20", "-rss_limit_mb=2048", "-print_final_stats=1",
                        "-artifact_prefix=" + str(found) + "/", str(live), str(FUZZ / "corpus" / name)] + saved,
                       capture_output=True, text=True)
    res["measured"] = time.monotonic() - start
    res["execs"] = final_stat(r.stderr, "number_of_executed_units")
    new = [f.name for f in files_in(found) if f.name not in before]
    if r.returncode != 0 or new:
        res.update(kind="failure", text="exit %d, new inputs in %s: %s\n%s" % (r.returncode, found, new, r.stderr[-3000:]))
    else:
        problem = merge_corpus(exe, live)
        if problem:
            res.update(kind="error", text=problem)
    res["corpus_files"] = len(files_in(live))
    if seconds > 0 and res["measured"] < MIN_SHARE * seconds and not res["kind"]:
        res.update(kind="error", text="measured %.1f s of %d s requested (less than %d %%)" % (res["measured"], seconds, MIN_SHARE * 100))
    return res


def write_junit(path, cases):
    """cases: list of (name, seconds requested, result dict)."""
    suite = ET.Element("testsuite", name="fuzz", tests=str(len(cases)),
                       failures=str(sum(1 for c in cases if c[2]["kind"] == "failure")),
                       errors=str(sum(1 for c in cases if c[2]["kind"] == "error")))
    for name, requested, res in cases:
        case = ET.SubElement(suite, "testcase", classname="fuzz", name=name, time="%.1f" % res["measured"])
        props = ET.SubElement(case, "properties")
        for key, value in (("seconds_requested", requested), ("seconds_measured", "%.1f" % res["measured"]),
                           ("execs", res["execs"]), ("corpus_files", res["corpus_files"])):
            ET.SubElement(props, "property", name=key, value=str(value))
        if res["kind"]:
            ET.SubElement(case, res["kind"], message=res["kind"]).text = res["text"]
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    root = ET.Element("testsuites")
    root.append(suite)
    ET.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)


def install_deps(cache=None):
    """Fetches the Nim packages of the project before the fuzzing starts (the runner has no step for it).
    The fuzzing itself needs no network."""
    if cache is not None:
        (Path(cache) / "nimble").mkdir(parents=True, exist_ok=True)
    return subprocess.run(["nimble", "install", "--depsOnly", "-y"], cwd=ROOT, env=tool_env(cache)).returncode


def fuzz(seconds, corpus, crashes, junit, out, deps=True, cache=None):
    bits = mmap_rnd_bits()
    if bits is None:
        print("note: vm.mmap_rnd_bits could not be read here, so it was not checked (the runner must have it at %d or less)" % MAX_MMAP_RND_BITS)
    elif bits > MAX_MMAP_RND_BITS:
        print("error: vm.mmap_rnd_bits is %d, above %d: an AddressSanitizer binary of an old libasan then crashes at start; "
              "the owner sets it with sysctl" % (bits, MAX_MMAP_RND_BITS), file=sys.stderr)
        return 2
    names = targets()
    if not names:
        print("error: no fuzz target in %s" % FUZZ, file=sys.stderr)
        return 2
    if deps and install_deps(cache) != 0:
        print("error: nimble could not install the packages of the project", file=sys.stderr)
        return 1
    if build(out, cache) != 0:
        print("error: a target did not build (it is an error case in the JUnit file)", file=sys.stderr)
    each = seconds // len(names)
    cases = []
    for name in names:
        res = run_target(out, name, each, corpus, crashes)
        cases.append((name, each, res))
        print("fuzz %s %s %.0fs requested=%d execs=%d corpus_files=%d" % (
            name, res["kind"] or "ok", res["measured"], each, res["execs"], res["corpus_files"]), flush=True)
    if junit:
        write_junit(junit, cases)
    return 1 if any(c[2]["kind"] for c in cases) else 0


def main(argv):
    if argv[:1] == ["build"]:
        b = argparse.ArgumentParser(prog="fuzz.py build")
        b.add_argument("--out", default=str(ROOT / "build" / "fuzz"))
        return build(Path(b.parse_args(argv[1:]).out))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--seconds", type=int, required=True, help="seconds for all targets together (0: replay only)")
    ap.add_argument("--corpus", required=True, help="folder that outlives the run: <target>/ for each target")
    ap.add_argument("--crashes", required=True, help="folder for the failing inputs: <target>/ for each target")
    ap.add_argument("--cache", help="folder for the Nim packages and the compiler caches; it may be wiped at any time")
    ap.add_argument("--junit", required=True, help="JUnit XML file to write")
    ap.add_argument("--out", default=str(ROOT / "build" / "fuzz"), help="where the targets are built")
    ap.add_argument("--no-install-deps", action="store_true",
                    help="do not run nimble install --depsOnly (the packages are there already, e.g. in the image of ClusterFuzzLite)")
    a = ap.parse_args(argv)
    if a.seconds < 0:
        ap.error("--seconds must not be negative")
    return fuzz(a.seconds, Path(a.corpus).resolve(), Path(a.crashes).resolve(), a.junit, Path(a.out), deps=not a.no_install_deps,
                cache=Path(a.cache).resolve() if a.cache else None)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
