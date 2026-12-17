#!/usr/bin/env python3
"""Tests of tools/repro.py (the verdict and the XML; the builds themselves run in CI)."""
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import repro  # noqa: E402


class Verdict(unittest.TestCase):
    def test_same_hash_is_no_problem(self):
        self.assertEqual(repro.verdict("a", "a"), [])

    def test_different_hash_is_a_problem(self):
        self.assertEqual(len(repro.verdict("a", "b")), 1)

    def test_sha256_of_a_file(self):
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "x"
            f.write_bytes(b"abc")
            self.assertEqual(repro.sha256(f), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

    def test_junit_marks_a_failure(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "r.xml"
            repro.write_junit(p, ["differ"], "a")
            self.assertEqual(len(list(ET.parse(p).getroot().iter("failure"))), 1)
            repro.write_junit(p, [], "a")
            self.assertEqual(len(list(ET.parse(p).getroot().iter("failure"))), 0)


if __name__ == "__main__":
    from test_analyze import Recorder, write_junit  # the same recorder of results as the other tool tests
    junit = sys.argv[sys.argv.index("--junit") + 1] if "--junit" in sys.argv else None
    tests = unittest.defaultTestLoader.loadTestsFromModule(sys.modules[__name__])
    res = unittest.TextTestRunner(resultclass=Recorder, verbosity=2).run(tests)
    if junit:
        write_junit(junit, res, "test_repro")
    sys.exit(0 if res.wasSuccessful() and not res.skipped else 1)
