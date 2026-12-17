#!/usr/bin/env python3
"""Tests of tools/coverage.py (the merge of the reports, the shares and the XML; the run itself is in CI)."""
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import coverage  # noqa: E402


def report(name, counts):
    return {"files": [{"file": name, "lines": [{"line_number": i + 1, "count": c} for i, c in enumerate(counts)]}]}


class Merge(unittest.TestCase):
    def test_a_line_is_covered_when_any_report_ran_it(self):
        seen = {}
        coverage.merge(seen, report("/r/src/a.nim", [0, 1, 0]))
        coverage.merge(seen, report("/r/src/a.nim", [3, 0, 0]))
        self.assertEqual(coverage.summarize(seen, "/r/src/"), {"/r/src/a.nim": (2, 3)})

    def test_only_nim_files_under_the_prefix_count(self):
        seen = {}
        coverage.merge(seen, report("/r/src/a.nim", [1]))
        coverage.merge(seen, report("/r/tests/t.nim", [1]))
        coverage.merge(seen, report("/usr/lib/x.c", [1]))
        self.assertEqual(list(coverage.summarize(seen, "/r/src/")), ["/r/src/a.nim"])

    def test_percent(self):
        self.assertEqual(coverage.percent({"a": (1, 2), "b": (2, 4)}), 50.0)
        self.assertEqual(coverage.percent({}), 0.0)


class Junit(unittest.TestCase):
    def failures(self, summary, total, minimum):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "c.xml"
            coverage.write_junit(p, summary, total, minimum)
            return len(list(ET.parse(p).getroot().iter("failure")))

    def test_total_below_the_minimum_fails(self):
        self.assertEqual(self.failures({"/r/src/a.nim": (1, 2)}, 50.0, 80.0), 1)

    def test_total_at_the_minimum_passes(self):
        self.assertEqual(self.failures({"/r/src/a.nim": (4, 5)}, 80.0, 80.0), 0)

    def test_a_file_that_no_test_ran_fails(self):
        self.assertEqual(self.failures({"/r/src/a.nim": (0, 5)}, 90.0, 80.0), 1)


if __name__ == "__main__":
    from test_analyze import Recorder, write_junit
    junit = sys.argv[sys.argv.index("--junit") + 1] if "--junit" in sys.argv else None
    tests = unittest.defaultTestLoader.loadTestsFromModule(sys.modules[__name__])
    res = unittest.TextTestRunner(resultclass=Recorder, verbosity=2).run(tests)
    if junit:
        write_junit(junit, res, "test_coverage")
    sys.exit(0 if res.wasSuccessful() and not res.skipped else 1)
