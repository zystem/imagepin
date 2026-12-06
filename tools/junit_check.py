#!/usr/bin/env python3
"""Reads the JUnit XML files that the test run wrote and decides from them.

The exit code of the test run is the first verdict; this is the second: a
result file that is missing or not closed is a failure even when the exit
code was 0 (a test that leaves the process early ends with 0).

usage: junit_check.py DIR [NAME ...]   NAME: a result file that must exist (without .xml)
"""
import sys
import xml.etree.ElementTree as ET
from pathlib import Path


def main(argv):
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    directory = Path(argv[1])
    required = argv[2:]
    files = sorted(directory.glob("*.xml"))
    problems = []
    for name in required:
        if not (directory / (name + ".xml")).is_file():
            problems.append("missing result file: %s.xml" % name)
    if not files:
        problems.append("no *.xml in %s" % directory)
    total = failed = 0
    for path in files:
        try:
            root = ET.parse(path).getroot()
        except ET.ParseError as e:
            problems.append("%s is not well-formed: %s" % (path.name, e))
            continue
        suites = list(root.iter("testsuite"))
        n = sum(int(s.get("tests", 0)) for s in suites)
        bad = sum(int(s.get("failures", 0)) + int(s.get("errors", 0)) for s in suites)
        print("%-20s %4d tests %3d failed" % (path.name, n, bad))
        if n == 0:
            problems.append("%s holds no tests" % path.name)
        total += n
        failed += bad
    print("total %d tests, %d failed" % (total, failed))
    if failed:
        problems.append("%d test(s) failed" % failed)
    for p in problems:
        print("FAIL: " + p, file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
