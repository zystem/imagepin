import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOL = Path(__file__).with_name("junit_check.py")
GOOD = '<testsuites><testsuite name="s" tests="3" failures="0" errors="0"/></testsuites>'
BAD = '<testsuites><testsuite name="s" tests="3" failures="1" errors="1"/></testsuites>'


def run(directory, *names):
    return subprocess.run([sys.executable, "-I", str(TOOL), str(directory), *names],
                          capture_output=True, text=True)


class JunitCheck(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_good_run_passes_and_counts(self):
        (self.dir / "a.xml").write_text(GOOD)
        r = run(self.dir, "a")
        self.assertEqual(r.returncode, 0)
        self.assertIn("total 3 tests, 0 failed", r.stdout)

    def test_failures_and_errors_both_count(self):
        (self.dir / "a.xml").write_text(BAD)
        r = run(self.dir)
        self.assertEqual(r.returncode, 1)
        self.assertIn("total 3 tests, 2 failed", r.stdout)

    def test_missing_required_file_fails(self):
        (self.dir / "a.xml").write_text(GOOD)
        r = run(self.dir, "a", "b")
        self.assertEqual(r.returncode, 1)
        self.assertIn("missing result file: b.xml", r.stderr)

    def test_file_not_closed_fails(self):
        (self.dir / "a.xml").write_text(GOOD[:-20])
        r = run(self.dir)
        self.assertEqual(r.returncode, 1)
        self.assertIn("not well-formed", r.stderr)

    def test_empty_directory_fails(self):
        r = run(self.dir)
        self.assertEqual(r.returncode, 1)
        self.assertIn("no *.xml", r.stderr)

    def test_file_with_no_tests_fails(self):
        (self.dir / "a.xml").write_text('<testsuites><testsuite name="s" tests="0"/></testsuites>')
        r = run(self.dir)
        self.assertEqual(r.returncode, 1)
        self.assertIn("holds no tests", r.stderr)


if __name__ == "__main__":
    unittest.main()
