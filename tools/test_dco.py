#!/usr/bin/env python3
"""Tests of tools/dco.py."""
import importlib.util
import sys
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("dco", HERE / "dco.py")
dco = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dco)


class Unsigned(unittest.TestCase):
    def test_signed_commit_passes(self):
        self.assertEqual(dco.unsigned([("a", "A", "Fix\n\nSigned-off-by: A B <a@example.org>\n")]), [])

    def test_commit_without_the_line_fails(self):
        self.assertEqual(dco.unsigned([("a", "A", "Fix\n")]), ["a"])

    def test_the_line_needs_a_name_and_an_address(self):
        for line in ("Signed-off-by: A B", "Signed-off-by: <a@example.org>", "signed-off-by: A <a@b.c>"):
            self.assertEqual(dco.unsigned([("a", "A", "Fix\n\n" + line + "\n")]), ["a"], line)

    def test_a_line_in_the_middle_of_the_message_counts(self):
        self.assertEqual(dco.unsigned([("a", "A", "Fix\n\nSigned-off-by: A <a@b.c>\nCo-Authored-By: C <c@d.e>\n")]), [])

    def test_bots_are_exempt(self):
        self.assertEqual(dco.unsigned([("a", "dependabot[bot]", "Bump x\n")]), [])

    def test_only_the_bad_ones_are_listed(self):
        commits = [("a", "A", "x\n\nSigned-off-by: A <a@b.c>"), ("b", "A", "y"), ("c", "A", "z")]
        self.assertEqual(dco.unsigned(commits), ["b", "c"])

    def test_options_as_arguments_are_refused(self):
        self.assertEqual(dco.main(["--all", "HEAD"]), 2)
        self.assertEqual(dco.main(["HEAD"]), 2)


if __name__ == "__main__":
    unittest.main()
