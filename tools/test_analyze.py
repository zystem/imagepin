#!/usr/bin/env python3
"""Tests of tools/analyze.py: the analyzer must report a real fault, and stay quiet on clean C.

usage: test_analyze.py [--junit FILE]   (needs clang with the analyzer)
"""
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import analyze  # noqa: E402

BAD = """#include <stdlib.h>
int f(int n) { int *p = malloc(sizeof(int)); if (n > 0) { return 1; } free(p); return 0; }
int g(int *q) { if (q == 0) { } return *q; }
int h(void) { int *p = malloc(4); free(p); return *p; }
"""
GOOD = "int add(int a, int b) { return a + b; }\n"


class AnalyzeTest(unittest.TestCase):
    def check(self, text):
        with tempfile.TemporaryDirectory() as d:
            c = Path(d) / "t.c"
            c.write_text(text)
            return analyze.analyze_file(c, [], [], Path(d) / "t.plist")

    def test_reports_leak_null_and_use_after_free(self):
        code, findings, err, _ = self.check(BAD)
        self.assertEqual(code, 0, err)
        checks = " ".join(f["check"] for f in findings)
        self.assertIn("unix.Malloc", checks)  # the leak and the use after free
        self.assertIn("core.NullDereference", checks)
        self.assertGreaterEqual(len(findings), 3, findings)

    def test_dead_stores_are_dropped_and_counted(self):
        code, findings, err, dropped = self.check("int f(void) { int x = 1; x = 2; return 0; }\n")
        self.assertEqual(code, 0, err)
        self.assertEqual(findings, [])
        self.assertGreaterEqual(dropped, 1)

    def test_clean_c_has_no_report(self):
        code, findings, err, _ = self.check(GOOD)
        self.assertEqual(code, 0, err)
        self.assertEqual(findings, [])

    def test_flags_of_takes_includes_and_defines_only(self):
        inc, dfn = analyze.flags_of("gcc -c -w -I/a/b -isystem/x -DFOO=1 -O3 -o t.o t.c")
        self.assertEqual(inc, ["-I/a/b", "-isystem/x"])
        self.assertEqual(dfn, ["-DFOO=1"])

    def test_known_report_is_matched_once_and_the_rest_is_new_or_stale(self):
        f = {"where": "a.c:1", "check": "core.X", "function": "f", "text": "t"}
        k = {"module": "m", "check": "core.X", "function": "f", "text": "t", "reason": "r"}
        gone = {"module": "m", "check": "core.Y", "function": "g", "text": "u", "reason": "r"}
        other = {"module": "other", "check": "core.Z", "function": "h", "text": "v", "reason": "r"}
        opt = dict(gone, check="core.O", optional=True)
        new, matched, stale = analyze.split_known([f, dict(f)], "m", [k, gone, other, opt])
        self.assertEqual(len(matched), 1)   # an entry matches one report only
        self.assertEqual(len(new), 1)       # the second equal report is new
        self.assertEqual(stale, [gone])     # an entry of the module without a report; other modules and optional entries are not looked at

    def test_every_known_entry_has_a_reason(self):
        import json
        entries = json.loads((Path(analyze.__file__).parent / "analyze-known.json").read_text())
        self.assertGreater(len(entries), 0)
        for k in entries:
            self.assertTrue(k["reason"].strip(), k)

    def test_junit_has_one_case_per_module_and_a_failure(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "a.xml"
            analyze.write_junit(p, [("a.c", []), ("b.c", ["b.c:1: bad"])])
            root = ET.parse(p).getroot()
            self.assertEqual(len(list(root.iter("testcase"))), 2)
            self.assertEqual(len(list(root.iter("failure"))), 1)


class Recorder(unittest.TextTestResult):
    def __init__(self, *a, **kw):
        super().__init__(*a, **kw)
        self.cases = []

    def addSuccess(self, test):
        super().addSuccess(test)
        self.cases.append((test, None, ""))

    def addFailure(self, test, err):
        super().addFailure(test, err)
        self.cases.append((test, "failure", self.failures[-1][1]))

    def addError(self, test, err):
        super().addError(test, err)
        self.cases.append((test, "error", self.errors[-1][1]))

    def addSkip(self, test, reason):
        super().addSkip(test, reason)
        self.cases.append((test, "skipped", reason))


def write_junit(path, result, name="analyze"):
    suite = ET.Element("testsuite", name=name, tests=str(len(result.cases)),
                       failures=str(len(result.failures)), errors=str(len(result.errors)),
                       skipped=str(len(result.skipped)))
    for test, kind, text in result.cases:
        case = ET.SubElement(suite, "testcase", classname=type(test).__name__, name=test._testMethodName)
        if kind:
            ET.SubElement(case, kind, message=kind).text = text
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    root = ET.Element("testsuites")
    root.append(suite)
    ET.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)


if __name__ == "__main__":
    junit = None
    if "--junit" in sys.argv:
        junit = sys.argv[sys.argv.index("--junit") + 1]
    tests = unittest.defaultTestLoader.loadTestsFromModule(sys.modules[__name__])
    res = unittest.TextTestRunner(resultclass=Recorder, verbosity=2).run(tests)
    if junit:
        write_junit(junit, res)
    sys.exit(0 if res.wasSuccessful() and not res.skipped else 1)
