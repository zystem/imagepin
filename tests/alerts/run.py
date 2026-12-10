#!/usr/bin/env python3
"""Renders the PrometheusRule of the chart and runs promtool's rule tests on it.

Needs helm, promtool and python3 with PyYAML. A tool that is missing stops the
run with exit code 2 and says which one: the check is never dropped in silence.
With --junit FILE it also writes the two steps as JUnit XML.
"""
import argparse
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent

try:
    import yaml
except ImportError:
    yaml = None


def write_junit(path, results):
    suite = ET.Element("testsuite", name="alerts", tests=str(len(results)),
                       failures=str(sum(1 for _, rc, _ in results if rc != 0)), errors="0")
    for name, rc, output in results:
        case = ET.SubElement(suite, "testcase", classname="alerts", name=name)
        if rc != 0:
            failure = ET.SubElement(case, "failure", message="exit code %d" % rc)
            failure.text = output[-2000:]
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    root = ET.Element("testsuites")
    root.append(suite)
    ET.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)


def run(cmd):
    r = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    return r


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--junit", metavar="FILE", help="also write the results as JUnit XML")
    args = parser.parse_args(argv)

    missing = [t for t in ("helm", "promtool") if shutil.which(t) is None]
    if yaml is None:
        missing.append("PyYAML (python3 module yaml)")
    if missing:
        print("cannot run the alert tests, missing: " + ", ".join(missing), file=sys.stderr)
        return 2

    rendered = run(["helm", "template", "t", "helm/imagepin", "--namespace", "tools",
                    "--set", "clusterName=prod-1", "--set", "prometheusRule.enabled=true", "--set", "harbor.apiUrl=https://harbor.test/api/v2.0",
                    "--show-only", "templates/prometheusrule.yaml"])
    if rendered.returncode != 0:
        return 1
    doc = yaml.safe_load(rendered.stdout)
    out = ROOT / "build" / "alert-rules.yaml"
    out.parent.mkdir(exist_ok=True)
    out.write_text(yaml.safe_dump({"groups": doc["spec"]["groups"]}))

    results = []
    for name, cmd in (("promtool check rules", ["promtool", "check", "rules", str(out)]),
                      ("promtool test rules", ["promtool", "test", "rules", "tests/alerts/rules_test.yaml"])):
        r = run(cmd)
        results.append((name, r.returncode, r.stdout + r.stderr))
        if r.returncode != 0:
            break
    if args.junit:
        write_junit(args.junit, results)
    return 0 if results and all(rc == 0 for _, rc, _ in results) and len(results) == 2 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
