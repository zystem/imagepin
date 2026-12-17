#!/usr/bin/env python3
"""Statement coverage of the program's Nim source by its unit tests (gcov over the generated C).

Each unit test is built with `--debugger:native` (the C carries `#line` of the Nim source) and with gcc's
`--coverage`, in its own nimcache, and run. `gcov --json-format` then reports, for each line of the Nim files
under `src/`, how often it ran. A line counts as covered when any test ran it. The result is the share of the
lines that hold code (`gcov` marks the others) and ran.

The verdict is JUnit XML: one case for the total against `--min` (a share, in percent) and one case for
each file with no test running any of its lines.

usage: coverage.py --out DIR [--min PERCENT] [--junit FILE]
"""
import argparse
import json
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

TESTS = ["t_imageref", "t_kube", "t_harbor", "t_pullsecret", "t_pinner"]
NIM = ["-d:ssl", "--threads:on", "--mm:orc", "--path:src", "--debugger:native", "--passC:--coverage", "--passL:--coverage"]


def run(args, **kw):
    """Starts a program with an argument list (never through a shell)."""
    return subprocess.run(args, check=False, text=True, capture_output=True, **kw)


def merge(lines_by_file, report):
    """Adds the files of one gcov JSON report: a line is covered when any report ran it. Returns nothing."""
    for f in report.get("files", []):
        name = f["file"]
        seen = lines_by_file.setdefault(name, {})
        for ln in f.get("lines", []):
            number = ln["line_number"]
            seen[number] = max(seen.get(number, 0), ln["count"])


def summarize(lines_by_file, prefix):
    """Returns {file: (covered, total)} for the files whose path starts with `prefix`."""
    out = {}
    for name, seen in sorted(lines_by_file.items()):
        if name.startswith(prefix) and name.endswith(".nim"):
            out[name] = (sum(1 for c in seen.values() if c > 0), len(seen))
    return out


def percent(summary):
    covered = sum(c for c, _ in summary.values())
    total = sum(t for _, t in summary.values())
    return 100.0 * covered / total if total else 0.0


def write_junit(path, summary, total, minimum):
    suite = ET.Element("testsuite", name="coverage")
    cases = []
    case = ET.Element("testcase", classname="coverage", name="statement coverage of src/ is at least %g%%" % minimum)
    ET.SubElement(case, "system-out").text = "%.1f%%" % total
    if total < minimum:
        ET.SubElement(case, "failure", message="%.1f%% < %g%%" % (total, minimum))
    cases.append(case)
    for name, (covered, count) in summary.items():
        c = ET.Element("testcase", classname="coverage", name="some line of %s ran" % name.split("/src/")[-1])
        ET.SubElement(c, "system-out").text = "%d of %d lines" % (covered, count)
        if covered == 0:
            ET.SubElement(c, "failure", message="no test ran %s" % name)
        cases.append(c)
    suite.set("tests", str(len(cases)))
    suite.set("failures", str(sum(1 for c in cases if c.find("failure") is not None)))
    for c in cases:
        suite.append(c)
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    root = ET.Element("testsuites")
    root.append(suite)
    ET.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--out", required=True)
    ap.add_argument("--min", type=float, default=80.0)
    ap.add_argument("--junit")
    a = ap.parse_args(argv)
    out = Path(a.out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    root = Path.cwd().resolve()
    lines = {}
    for t in TESTS:
        cache = out / ("nc_" + t)
        built = run(["nim", "c", "-r", *NIM, "--nimcache:" + str(cache), "--out:" + str(out / t), "tests/%s.nim" % t])
        if built.returncode != 0:
            print(built.stdout[-3000:] + built.stderr[-3000:], file=sys.stderr)
            print("FAIL: %s did not build or did not pass" % t, file=sys.stderr)
            return 2
        for gcda in sorted(cache.glob("*.gcda")):
            g = run(["gcov", "--json-format", "--stdout", str(gcda)])
            for chunk in g.stdout.splitlines():
                if chunk.strip().startswith("{"):
                    merge(lines, json.loads(chunk))
        print("ran %s" % t)
    summary = summarize(lines, str(root / "src") + "/")
    for name, (covered, total) in summary.items():
        print("%-45s %4d of %4d lines  %5.1f%%" % (name[len(str(root)) + 1:], covered, total, 100.0 * covered / total if total else 0))
    total = percent(summary)
    print("total %.1f%% (minimum %g%%)" % (total, a.min))
    if a.junit:
        write_junit(a.junit, summary, total, a.min)
    return 0 if total >= a.min and all(c > 0 for c, _ in summary.values()) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
