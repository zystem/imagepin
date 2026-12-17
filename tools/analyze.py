#!/usr/bin/env python3
"""Static analysis of the C that Nim makes from the program (the Clang Static Analyzer).

Nim compiles the program to C. This tool lets Nim write that C (`nim c --compileOnly`),
then runs `clang --analyze` over the C of the modules of this project (`@mimagepin*.c`;
the libraries come with their own checks and are not analyzed here) with the default
checkers: `core` (null dereference, use of an undefined value, division by zero, stack
address escape), `unix` (leaks, double free, use after free, misuse of the memory and file
functions), `security` and `deadcode`. Any report is a failure; no checker is switched off.

A report that was read and judged not to be a fault is listed with its reason in tools/analyze-known.json
(module, check, function, text); a report that is not in the list fails the run, and so does an entry that no
report matches any more (except an entry marked `optional`, for a report that only some C libraries make).

One kind of report is dropped, and counted in the output: dead stores into the temporaries
that Nim makes (`T1_`...), which are the way the code is generated and no fault of the program.

The verdict is a JUnit XML file (one test case per module); the reports are read
from the plist that the analyzer writes, never from its console text.

usage: analyze.py --out DIR [--junit FILE]
       analyze.py --check-file FILE.c   (runs the analyzer on one C file; for the tests)
"""
import argparse
import json
import plistlib
import shlex
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

# The only reports that are dropped: dead stores into the temporaries that Nim makes (`T1_`...). They are the way
# the code is generated and no fault of the program. Every other report of the default checkers fails the run,
# and the number dropped is printed, so a change in it is seen.
DROPPED_CHECKS = {"deadcode.DeadStores"}
NIM_ARGS = ["-d:release", "-d:ssl", "--threads:on", "--mm:orc", "--path:src"]


def run(args, **kw):
    """Starts a program with an argument list (never through a shell)."""
    return subprocess.run(args, check=False, text=True, capture_output=True, **kw)


def analyze_file(source, includes, defines, plist):
    """Analyzes one C file; returns (exit code, list of report dicts, stderr, number of dropped reports)."""
    cmd = ["clang", "--analyze", "-Xclang", "-analyzer-output=plist", "-w", "-D_DEFAULT_SOURCE"]
    cmd += includes + defines + ["-o", str(plist), "--", str(source)]
    done = run(cmd)
    findings, dropped = [], 0
    if plist.is_file():
        data = plistlib.loads(plist.read_bytes())
        files = data.get("files", [])
        for d in data.get("diagnostics", []):
            if d.get("check_name") in DROPPED_CHECKS:
                dropped += 1
                continue
            loc = d["location"]
            findings.append({"where": "%s:%d" % (files[loc["file"]], loc["line"]), "check": d.get("check_name", "?"),
                             "function": d.get("issue_context", "?"), "text": d["description"]})
    return done.returncode, findings, done.stderr, dropped


def show(f):
    return "%s: %s [%s] in %s" % (f["where"], f["text"], f["check"], f["function"])


def split_known(findings, module, known):
    """Splits the reports into (new, known, stale): `known` is the list of entries of analyze-known.json.

    An entry names the module, the check, the function and the text of one report that was read and judged
    not to be a fault; it matches at most once. A report that no entry matches is new (a failure), and an entry
    that no report matches is stale (a failure too: the list must say what is true).
    """
    left = [k for k in known if k["module"] == module]
    new, matched = [], []
    for f in findings:
        for k in left:
            if (k["check"], k["function"], k["text"]) == (f["check"], f["function"], f["text"]):
                left.remove(k)
                matched.append(f)
                break
        else:
            new.append(f)
    return new, matched, [k for k in left if not k.get("optional")]


def flags_of(command):
    """The -I and -D flags of a C compile command that Nim wrote (split like a shell would, but no shell runs)."""
    includes, defines = [], []
    for tok in shlex.split(command):
        if tok.startswith("-I") or tok.startswith("-isystem"):
            includes.append(tok)
        elif tok.startswith("-D"):
            defines.append(tok)
    return includes, defines


def write_junit(path, cases):
    suite = ET.Element("testsuite", name="analyze", tests=str(len(cases)),
                       failures=str(sum(1 for c in cases if c[1])))
    for name, problems in cases:
        case = ET.SubElement(suite, "testcase", classname="analyze", name=name)
        if problems:
            fail = ET.SubElement(case, "failure", message="%d report(s)" % len(problems))
            fail.text = "\n".join(problems)
    path.parent.mkdir(parents=True, exist_ok=True)
    root = ET.Element("testsuites")
    root.append(suite)
    ET.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", help="directory for the generated C and the reports")
    ap.add_argument("--junit", help="JUnit XML file to write")
    ap.add_argument("--known", default=str(Path(__file__).resolve().parent / "analyze-known.json"),
                    help="reports that were read and judged not to be faults (default: tools/analyze-known.json)")
    ap.add_argument("--check-file", help="analyze one C file and print the reports")
    a = ap.parse_args(argv)

    if a.check_file:
        code, findings, err, _ = analyze_file(Path(a.check_file), [], [], Path(a.check_file + ".plist"))
        for f in findings:
            print(show(f))
        if code != 0 and not findings:
            print(err, file=sys.stderr)
            return 2
        return 1 if findings else 0

    if not a.out:
        ap.error("--out is required")
    out = Path(a.out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    cache = out / "nimcache"
    made = run(["nim", "c", "--compileOnly", *NIM_ARGS, "--nimcache:" + str(cache),
                "--out:" + str(out / "imagepin"), "src/imagepin.nim"])
    if made.returncode != 0:
        print(made.stdout + made.stderr, file=sys.stderr)
        print("FAIL: nim could not make the C files", file=sys.stderr)
        return 2
    compile_list = json.loads((cache / "imagepin.json").read_text())["compile"]
    modules = [(Path(src), cmd) for src, cmd in compile_list if Path(src).name.startswith("@mimagepin") and src.endswith(".c")]
    if not modules:
        print("FAIL: no C file of the project was found in the Nim output", file=sys.stderr)
        return 2

    known = json.loads(Path(a.known).read_text())
    cases, total, dropped_total, known_total = [], 0, 0, 0
    for src, cmd in sorted(modules):
        includes, defines = flags_of(cmd)
        code, findings, err, dropped = analyze_file(src, includes, defines, out / (src.name + ".plist"))
        dropped_total += dropped
        if code != 0 and not findings:
            findings = [{"where": src.name, "check": "analyzer", "function": "-",
                         "text": "stopped with exit code %d: %s" % (code, err.strip()[:500])}]
        new, matched, stale = split_known(findings, src.name, known)
        problems = [show(f) for f in new] + ["stale entry of analyze-known.json (no such report any more): %s in %s: %s" % (k["check"], k["function"], k["text"]) for k in stale]
        total += len(problems)
        known_total += len(matched)
        print("%-40s %d new, %d known" % (src.name, len(new), len(matched)))
        for line in problems:
            print("  " + line)
        cases.append((src.name, problems))
    if a.junit:
        write_junit(Path(a.junit), cases)
    print("%d module(s), %d problem(s); %d known report(s) (analyze-known.json); %d dead-store report(s) of generated temporaries dropped" % (len(cases), total, known_total, dropped_total))
    return 1 if total else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
