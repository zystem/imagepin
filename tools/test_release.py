#!/usr/bin/env python3
"""Tests of tools/release.py. With --junit FILE it also writes the results as JUnit XML."""
import json
import argparse
import importlib.util
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

sys.dont_write_bytecode = True  # no __pycache__ next to the tool
HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("release", HERE / "release.py")
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)

CHANGELOG = """# Changelog

## 0.2.0 - 2026-12-20

- Later.

## 0.1.0 - 2026-12-08

First release.

- One tag.

## 0.0.1 - 2026-11-01

- Old.
"""


class Done:
    def __init__(self, rc=0, stdout="", stderr=""):
        self.returncode, self.stdout, self.stderr = rc, stdout, stderr


class Tree:
    """A small copy of the files that release.py reads."""

    def __init__(self, nimble="0.1.0", chart="0.1.0", app='"0.1.0"', changelog=CHANGELOG):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        (self.root / "helm/imagepin").mkdir(parents=True)
        (self.root / "imagepin.nimble").write_text('version       = "%s"\nauthor = "x"\n' % nimble)
        (self.root / "helm/imagepin/Chart.yaml").write_text(
            "apiVersion: v2\nname: imagepin\nversion: %s\nappVersion: %s\n" % (chart, app))
        if changelog is not None:
            (self.root / "CHANGELOG.md").write_text(changelog)
        self.notes = self.root / "notes.md"


class Check(unittest.TestCase):
    def run_check(self, tree, tag="v0.1.0", on_branch=True, tag_object="object x\n-----BEGIN SSH SIGNATURE-----\n"):
        calls = []

        def run(cmd, **kw):
            calls.append(cmd)
            if cmd[1] == "cat-file":
                return Done(0 if tag_object is not None else 128, stdout=tag_object or "")
            return Done(0 if on_branch else 1)
        rc = release.check(tree.root, tag, tree.notes, "origin/main", run=run)
        return rc, calls

    def test_good_tree_writes_its_section_only(self):
        t = Tree()
        rc, calls = self.run_check(t)
        self.assertEqual(rc, 0)
        self.assertEqual(t.notes.read_text(), "First release.\n\n- One tag.\n")
        self.assertEqual(calls, [["git", "merge-base", "--is-ancestor", "v0.1.0^{commit}", "origin/main"],
                                 ["git", "cat-file", "tag", "v0.1.0"]])

    def test_unsigned_or_lightweight_tag_fails(self):
        for obj in (None, "object x\ntag v0.1.0\n\nmessage only\n"):
            t = Tree()
            rc, _ = self.run_check(t, tag_object=obj)
            self.assertEqual(rc, 1, obj)
            self.assertFalse(t.notes.exists())

    def test_pgp_signature_is_accepted(self):
        rc, _ = self.run_check(Tree(), tag_object="x\n-----BEGIN PGP SIGNATURE-----\n")
        self.assertEqual(rc, 0)

    def test_tag_not_on_branch_fails(self):
        t = Tree()
        rc, _ = self.run_check(t, on_branch=False)
        self.assertEqual(rc, 1)
        self.assertFalse(t.notes.exists())

    def test_bad_tag_form_fails_before_anything(self):
        for tag in ("0.1.0", "v0.1", "v0.1.0-rc1", "release"):
            rc, calls = self.run_check(Tree(), tag=tag)
            self.assertEqual(rc, 1, tag)
            self.assertEqual(calls, [], tag)

    def test_each_version_must_match(self):
        for kw in ({"nimble": "0.1.1"}, {"chart": "0.2.0"}, {"app": "0.1.1"}):
            rc, _ = self.run_check(Tree(**kw))
            self.assertEqual(rc, 1, kw)

    def test_unquoted_app_version_is_read(self):
        rc, _ = self.run_check(Tree(app="0.1.0"))
        self.assertEqual(rc, 0)

    def test_missing_or_empty_section_fails(self):
        for log in (None, "# Changelog\n", "## 0.1.0 - 2026-12-08\n\n## 0.0.1\n- x\n", "## 0.1.00 - x\n- y\n"):
            rc, _ = self.run_check(Tree(changelog=log))
            self.assertEqual(rc, 1, log)

    def test_empty_branch_skips_git(self):
        t = Tree()
        rc = release.check(t.root, "v0.1.0", t.notes, "", run=lambda *a, **k: self.fail("git was called"))
        self.assertEqual(rc, 0)


class Chart(unittest.TestCase):
    DIGEST = "sha256:" + "ab" * 32

    def test_push_digest_is_read(self):
        t = Tree()
        dist = t.root / "dist"

        def run(cmd, **kw):
            if cmd[1] == "package":
                (dist / "imagepin-0.1.0.tgz").write_text("x")
                return Done()
            return Done(stdout="Pushed: ghcr.io/o/charts/imagepin:0.1.0\nDigest: %s\n" % self.DIGEST)
        self.assertEqual(release.chart(t.root, "0.1.0", "oci://ghcr.io/o/charts", dist, run=run), 0)

    def test_no_digest_or_failed_push_fails(self):
        for push in (Done(stdout="Pushed: x\n"), Done(rc=1, stderr="denied")):
            t = Tree()
            dist = t.root / "dist"

            def run(cmd, **kw):
                if cmd[1] == "package":
                    (dist / "imagepin-0.1.0.tgz").write_text("x")
                    return Done()
                return push
            self.assertEqual(release.chart(t.root, "0.1.0", "oci://r", dist, run=run), 1)

    def test_package_of_other_version_fails(self):
        t = Tree()
        dist = t.root / "dist"

        def run(cmd, **kw):
            if cmd[1] == "package":
                (dist / "imagepin-0.0.9.tgz").write_text("x")
                return Done()
            self.fail("pushed a package of another version")
        self.assertEqual(release.chart(t.root, "0.1.0", "oci://r", dist, run=run), 1)


class Sbom(unittest.TestCase):
    GOOD = '{"spdxVersion": "SPDX-2.3", "packages": [{"name": "imagepin"}]}'

    def run_sbom(self, done):
        with tempfile.TemporaryDirectory() as d:
            out = Path(d) / "a" / "x.spdx.json"
            rc = release.sbom("ghcr.io/o/i@sha256:ab", out, run=lambda cmd, **kw: done)
            return rc, out.is_file() and json.loads(out.read_text())

    def test_good_sbom_is_written(self):
        rc, doc = self.run_sbom(Done(stdout=self.GOOD))
        self.assertEqual(rc, 0)
        self.assertEqual(doc["packages"][0]["name"], "imagepin")

    def test_bad_sbom_fails_and_writes_nothing(self):
        for done in (Done(rc=1, stderr="no"), Done(stdout="null"), Done(stdout="not json"),
                     Done(stdout='{"spdxVersion": "x", "packages": [1]}'),
                     Done(stdout='{"spdxVersion": "SPDX-2.3", "packages": []}')):
            rc, wrote = self.run_sbom(done)
            self.assertEqual((rc, wrote), (1, False), done.stdout)


class Cli(unittest.TestCase):
    def test_bad_arguments_exit_2(self):
        r = subprocess.run([sys.executable, "-I", str(HERE / "release.py"), "check"], capture_output=True)
        self.assertEqual(r.returncode, 2)


class Recorder(unittest.TextTestResult):
    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        self.cases = []

    def addSuccess(self, test):
        super().addSuccess(test)
        self.cases.append((test, None, None))

    def addFailure(self, test, err):
        super().addFailure(test, err)
        self.cases.append((test, "failure", self._exc_info_to_string(err, test)))

    def addError(self, test, err):
        super().addError(test, err)
        self.cases.append((test, "error", self._exc_info_to_string(err, test)))

    def addSkip(self, test, reason):
        super().addSkip(test, reason)
        self.cases.append((test, "skipped", reason))


def write_junit(path, result):
    suite = ET.Element("testsuite", name="release", tests=str(len(result.cases)),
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


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--junit", metavar="FILE")
    args = parser.parse_args(argv)
    tests = unittest.defaultTestLoader.loadTestsFromModule(sys.modules[__name__])
    result = unittest.TextTestRunner(resultclass=Recorder, verbosity=2).run(tests)
    if args.junit:
        write_junit(args.junit, result)
    return 0 if result.wasSuccessful() and not result.skipped else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
