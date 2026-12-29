#!/usr/bin/env python3
"""Tests of tools/analyzer_deps.py (the parts that need no docker; the install itself runs in CI)."""
import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import analyzer_deps  # noqa: E402

DIGEST = "sha256:" + "a" * 64


class Image(unittest.TestCase):
    def test_first_from_line_is_the_image(self):
        text = "FROM ghcr.io/x/nim:2.4.4-alpine@%s AS builder\nRUN x\nFROM alpine:3@%s\n" % (DIGEST, DIGEST)
        self.assertEqual(analyzer_deps.builder_image(text), "ghcr.io/x/nim:2.4.4-alpine@" + DIGEST)

    def test_an_image_without_a_digest_is_refused(self):
        with self.assertRaises(SystemExit):
            analyzer_deps.builder_image("FROM alpine:3\n")

    def test_no_from_line_is_refused(self):
        with self.assertRaises(SystemExit):
            analyzer_deps.builder_image("RUN x\n")


class Copy(unittest.TestCase):
    def test_each_package_folder_is_copied_and_a_file_is_not(self):
        with tempfile.TemporaryDirectory() as d:
            pkgs, dest = Path(d) / "pkgs2", Path(d) / "dest"
            (pkgs / "a-1.0-x").mkdir(parents=True)
            (pkgs / "a-1.0-x" / "a.nim").write_text("x")
            (pkgs / "b-2.0-y").mkdir()
            (pkgs / "stray.txt").write_text("x")
            dest.mkdir()
            self.assertEqual(analyzer_deps.copy_packages(pkgs, dest), ["a-1.0-x", "b-2.0-y"])
            self.assertTrue((dest / "a-1.0-x" / "a.nim").is_file())
            self.assertFalse((dest / "stray.txt").exists())

    def test_no_package_is_a_failure(self):
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "pkgs2").mkdir()
            with self.assertRaises(SystemExit):
                analyzer_deps.copy_packages(Path(d) / "pkgs2", Path(d))


if __name__ == "__main__":
    from test_analyze import Recorder, write_junit  # the same recorder of results as the other tool tests
    junit = sys.argv[sys.argv.index("--junit") + 1] if "--junit" in sys.argv else None
    tests = unittest.defaultTestLoader.loadTestsFromModule(sys.modules[__name__])
    res = unittest.TextTestRunner(resultclass=Recorder, verbosity=2).run(tests)
    if junit:
        write_junit(junit, res, "test_analyzer_deps")
    sys.exit(0 if res.wasSuccessful() and not res.skipped else 1)
