#!/usr/bin/env python3
"""Checks that the program is built bit for bit the same twice from the same source.

It builds `build/imagepin` with `nimble buildPinner`, keeps its SHA-256, removes `build/` (so no
cache is reused) and builds again. The two hashes must be equal. The verdict is JUnit XML.

The directory of the source is part of the input: Nim puts a hash of the module path into the names of
the type-info symbols, so a build from another directory is a different file (seen on 2026-12-17: two
copies of the tree in `x/` and `yy/` gave two hashes). The Dockerfile and CI always build in one fixed
directory, and this check does the same.

usage: repro.py [--junit FILE]   (write the XML outside build/: this tool removes build/)
"""
import argparse
import hashlib
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

BUILD = Path("build")


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def build_once():
    """Builds from a clean `build/` and returns the SHA-256 of the binary."""
    if BUILD.exists():
        shutil.rmtree(BUILD)
    done = subprocess.run(["nimble", "buildPinner"], check=False, text=True, capture_output=True)
    if done.returncode != 0:
        raise RuntimeError("nimble buildPinner failed:\n" + done.stdout[-2000:] + done.stderr[-2000:])
    return sha256(BUILD / "imagepin")


def verdict(first, second):
    """Returns a list of problems (empty when the two builds are the same file)."""
    if first == second:
        return []
    return ["the two builds differ: %s and %s" % (first, second)]


def write_junit(path, problems, first):
    suite = ET.Element("testsuite", name="repro", tests="1", failures=str(1 if problems else 0))
    case = ET.SubElement(suite, "testcase", classname="repro", name="two builds of the same source are the same file")
    if problems:
        ET.SubElement(case, "failure", message="not repeatable").text = "\n".join(problems)
    else:
        ET.SubElement(case, "system-out").text = "sha256 " + first
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    root = ET.Element("testsuites")
    root.append(suite)
    ET.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--junit", metavar="FILE")
    a = ap.parse_args(argv)
    first = build_once()
    print("build 1: " + first)
    second = build_once()
    print("build 2: " + second)
    problems = verdict(first, second)
    for p in problems:
        print("FAIL: " + p, file=sys.stderr)
    if a.junit:
        write_junit(a.junit, problems, first)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
