#!/usr/bin/env python3
"""Tests of the parts of tools/fuzz.py that need no compiler: the seeding of the corpus, the reading of the
statistics of libFuzzer, the JUnit file, and the verdicts. The fuzzing itself is run by CI.

usage: test_fuzz.py [--junit FILE]
"""
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import fuzz  # noqa: E402
from test_analyze import Recorder, write_junit as write_results  # noqa: E402


class SeedCorpus(unittest.TestCase):
    def test_empty_folder_is_seeded_and_a_kept_corpus_is_not_touched(self):
        name = fuzz.targets()[0]
        with tempfile.TemporaryDirectory() as d:
            live = Path(d) / name
            n = fuzz.seed_corpus(name, live)
            self.assertEqual(n, len(fuzz.files_in(fuzz.FUZZ / "corpus" / name)))
            self.assertGreater(n, 0)
            (live / "learned").write_text("x")
            for f in fuzz.files_in(live):
                if f.name != "learned":
                    f.unlink()
            self.assertEqual(fuzz.seed_corpus(name, live), 0)   # not empty: no seed is added
            self.assertEqual([f.name for f in fuzz.files_in(live)], ["learned"])


class Stats(unittest.TestCase):
    def test_executions_are_read_from_the_final_stats(self):
        err = "x\nstat::number_of_executed_units: 12345\nstat::average_exec_per_sec: 9\n"
        self.assertEqual(fuzz.final_stat(err, "number_of_executed_units"), 12345)
        self.assertEqual(fuzz.final_stat("nothing", "number_of_executed_units"), 0)

    def test_mmap_rnd_bits_unreadable_is_none(self):
        self.assertIsNone(fuzz.mmap_rnd_bits("/no/such/file"))
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "v").write_text("28\n")
            self.assertEqual(fuzz.mmap_rnd_bits(str(Path(d) / "v")), 28)


class Cache(unittest.TestCase):
    def test_cache_moves_the_nimble_dir_only_when_given(self):
        self.assertEqual(fuzz.tool_env("/c")["NIMBLE_DIR"], "/c/nimble")
        import os
        self.assertEqual(fuzz.tool_env(None).get("NIMBLE_DIR"), os.environ.get("NIMBLE_DIR"))


class Junit(unittest.TestCase):
    def test_one_case_per_target_with_properties_and_a_failure(self):
        ok = {"kind": None, "text": "", "measured": 9.5, "execs": 100, "corpus_files": 7}
        bad = {"kind": "failure", "text": "crash", "measured": 1.0, "execs": 5, "corpus_files": 1}
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "sub" / "f.xml"
            fuzz.write_junit(p, [("a", 10, ok), ("b", 10, bad)])
            root = ET.parse(p).getroot()
            cases = list(root.iter("testcase"))
            self.assertEqual([c.get("name") for c in cases], ["a", "b"])
            props = {x.get("name"): x.get("value") for x in cases[0].iter("property")}
            self.assertEqual(props, {"seconds_requested": "10", "seconds_measured": "9.5", "execs": "100", "corpus_files": "7"})
            self.assertEqual(len(list(root.iter("failure"))), 1)
            self.assertEqual(root.find("testsuite").get("failures"), "1")


class Verdict(unittest.TestCase):
    def test_target_that_is_not_built_is_an_error(self):
        with tempfile.TemporaryDirectory() as d:
            res = fuzz.run_target(Path(d), "harbor", 10, Path(d) / "c", Path(d) / "x")
            self.assertEqual(res["kind"], "error")
            self.assertIn("not built", res["text"])

    def test_target_that_ran_too_short_is_an_error(self):
        # a fake target that exits at once with code 0 (and "merges" fine): far below 90 % of 10 seconds
        with tempfile.TemporaryDirectory() as d:
            exe = Path(d) / "fuzz_harbor"
            exe.write_text('#!/bin/sh\nif [ "$1" = -merge=1 ]; then echo x > "$2/kept"; fi\nexit 0\n')
            exe.chmod(0o755)
            res = fuzz.run_target(Path(d), "harbor", 10, Path(d) / "c", Path(d) / "x")
            self.assertEqual(res["kind"], "error", res)
            self.assertIn("measured", res["text"])

    def test_crashing_target_is_a_failure(self):
        with tempfile.TemporaryDirectory() as d:
            exe = Path(d) / "fuzz_harbor"
            exe.write_text("#!/bin/sh\nexit 77\n")
            exe.chmod(0o755)
            res = fuzz.run_target(Path(d), "harbor", 0, Path(d) / "c", Path(d) / "x")
            self.assertEqual(res["kind"], "failure")


if __name__ == "__main__":
    junit = sys.argv[sys.argv.index("--junit") + 1] if "--junit" in sys.argv else None
    tests = unittest.defaultTestLoader.loadTestsFromModule(sys.modules[__name__])
    res = unittest.TextTestRunner(resultclass=Recorder, verbosity=2).run(tests)
    if junit:
        write_results(junit, res, name="fuzz-tool")
    sys.exit(0 if res.wasSuccessful() and not res.skipped else 1)
