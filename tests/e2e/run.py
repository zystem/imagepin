#!/usr/bin/env python3
"""Runs the real binary against tests/e2e/fake_cluster.py: real HTTP, real /metrics.

Needs build/imagepin (nimble buildPinner) and python3; nothing else.
Prints one line per check ("ok   <name>" or "FAIL <name>"), exits 0 when all
passed, 1 when a check failed or imagepin did not do its cycles, 2 when a port
is busy. With --junit FILE it also writes the results as JUnit XML.

Environment: FAKE_PORT (default 18080), METRICS_PORT (18090): both below 32768,
the start of the kernel's own range. METRICS_OUT, STATE_OUT, LOG_OUT: files
that get a copy of the scraped metrics, the state of the fake Harbor and the
log of imagepin.
"""
import argparse
import base64
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
CYCLES = re.compile(r"^imagepin_cycles_total ([3-9]|[1-9][0-9]+)", re.M)


def port_in_use(port):
    with socket.socket() as s:
        s.settimeout(0.5)
        return s.connect_ex(("127.0.0.1", port)) == 0


def fetch(url, timeout=2):
    with urllib.request.urlopen(url, timeout=timeout) as r:
        return r.read().decode()


def wait_for(fn, seconds, step=0.1):
    """Calls fn until it returns something true; returns it, or None after `seconds`."""
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        try:
            result = fn()
            if result:
                return result
        except OSError:
            pass
        time.sleep(step)
    return None


def run_checks(state, metrics, auth):
    def tags(key, n):
        return [a["tags"] for a in state[key] if a["digest"].startswith("sha256:%04x" % n)][0]

    def pins(key, n):
        return [t for t in tags(key, n) if t == "imagepin-e2e"]

    def metric(name, labels=""):
        m = re.search(r"^%s%s (\S+)$" % (name, re.escape(labels)), metrics, re.M)
        return float(m.group(1)) if m else None

    sources = re.findall(r"^imagepin_source_up\{[^}]*\} (\S+)$", metrics, re.M)
    return [
        ("Pod image is pinned", len(pins("team/web", 1)) == 1),
        ("CronJob image is pinned", len(pins("team/job", 2)) == 1),
        ("scaled-to-zero Deployment image is pinned", len(pins("team/idle", 3)) == 1),
        ("the pin moved with the update", len(pins("team/up", 5)) == 0 and len(pins("team/up", 6)) == 1),
        ("of two images of one repository, the one pushed first carries the pin",
         len(pins("team/two", 7)) == 1 and len(pins("team/two", 8)) == 0),
        ("the pin of a repository that the cluster left is removed after the grace time", len(pins("team/old", 4)) == 0),
        ("the original tags are kept", "1.0" in tags("team/web", 1) and "1" in tags("team/old", 4)
         and "1" in tags("team/up", 5) and "2" in tags("team/up", 6)),
        ("a foreign image is counted, not pinned", metric("imagepin_images_foreign") == 1),
        ("five repositories carry the pin", metric("imagepin_images_pinned") == 5),
        ("the second image of a repository is counted as unpinned", metric("imagepin_images_unpinned") == 1),
        ("every request to Harbor carried the login from the mounted pull secret", auth["ok"] > 0 and auth["denied"] == 0),
        ("pins added once, not every cycle", metric("imagepin_pins_created_total") == 4),
        ("one pin moved", metric("imagepin_pins_moved_total") == 1),
        ("one pin removed", metric("imagepin_pins_removed_total") == 1),
        ("nothing is missing", metric("imagepin_images_missing") == 0),
        ("all sources up", len(sources) > 0 and all(float(v) == 1 for v in sources)),
        ("a success was recorded", (metric("imagepin_last_success_timestamp_seconds") or 0) > 0),
    ]


def write_junit(path, checks, extra_failure=None):
    suite = ET.Element("testsuite", name="e2e", tests=str(len(checks)),
                       failures=str(sum(1 for _, ok in checks if not ok)), errors="0")
    for name, ok in checks:
        case = ET.SubElement(suite, "testcase", classname="e2e", name=name)
        if not ok:
            ET.SubElement(case, "failure", message="check failed")
    if extra_failure:
        suite.set("errors", "1")
        suite.set("tests", str(len(checks) + 1))
        case = ET.SubElement(suite, "testcase", classname="e2e", name="the run")
        ET.SubElement(case, "error", message=extra_failure)
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    root = ET.Element("testsuites")
    root.append(suite)
    ET.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)


def copy_out(env_name, source):
    target = os.environ.get(env_name)
    if target:
        shutil.copyfile(source, target)


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--junit", metavar="FILE", help="also write the results as JUnit XML")
    args = parser.parse_args(argv)

    fake_port = int(os.environ.get("FAKE_PORT", "18080"))
    metrics_port = int(os.environ.get("METRICS_PORT", "18090"))
    for port in (fake_port, metrics_port):
        if port_in_use(port):
            print("port %d is in use: stop what holds it (a stray build/imagepin?) or set "
                  "FAKE_PORT and METRICS_PORT" % port, file=sys.stderr)
            return 2
    binary = ROOT / "build" / "imagepin"
    if not binary.is_file():
        print("%s is missing: run `nimble buildPinner`" % binary, file=sys.stderr)
        return 2

    work = Path(tempfile.mkdtemp(prefix="imagepin-e2e-"))
    procs = []
    try:
        fake = subprocess.Popen([sys.executable, "-I", str(ROOT / "tests/e2e/fake_cluster.py"), str(fake_port)])
        procs.append(fake)
        if not wait_for(lambda: fetch("http://127.0.0.1:%d/_state" % fake_port), 10):
            print("the fake cluster did not start", file=sys.stderr)
            return 1

        dockerconfig = work / "dockerconfig.json"
        dockerconfig.write_text(json.dumps({"auths": {
            "https://other.example": {"auth": base64.b64encode(b"wrong:login").decode()},
            "https://harbor.test": {"auth": base64.b64encode(b"robot$imagepin:s3cret").decode()}}}))
        env = dict(os.environ,
                   CLUSTER_NAME="e2e",
                   KUBE_API_URL="http://127.0.0.1:%d" % fake_port,
                   HARBOR_API_URL="http://127.0.0.1:%d/api/v2.0" % fake_port,
                   HARBOR_REGISTRY_HOSTS="harbor.test",
                   HARBOR_DOCKERCONFIG=str(dockerconfig),   # the login of Harbor is only in this file, as in a mounted pull secret
                   EXPORTER_PORT=str(metrics_port), BIND_ADDRESS="127.0.0.1",
                   PROM_LITE_DATA_DIR=str(work), REFRESH_INTERVAL_SECONDS="1",
                   UNPIN_AFTER_SECONDS="1", SWEEP_INTERVAL_SECONDS="1")
        log = work / "log"
        with open(log, "w") as logf:
            pinner = subprocess.Popen([str(binary)], env=env, stdout=logf, stderr=subprocess.STDOUT)
        procs.append(pinner)

        def three_cycles():
            if pinner.poll() is not None:
                raise RuntimeError("imagepin exited")
            text = fetch("http://127.0.0.1:%d/metrics" % metrics_port)
            return text if CYCLES.search(text) else None

        try:
            metrics = wait_for(three_cycles, 20, step=0.2)
        except RuntimeError:
            print("imagepin exited:", file=sys.stderr)
            print(log.read_text(), file=sys.stderr)
            if args.junit:
                write_junit(args.junit, [], "imagepin exited")
            return 1
        if metrics is None:
            print("imagepin did not finish 3 cycles in 20 seconds; its log:", file=sys.stderr)
            print(log.read_text(), file=sys.stderr)
            if args.junit:
                write_junit(args.junit, [], "no 3 cycles in 20 seconds")
            return 1

        state_text = fetch("http://127.0.0.1:%d/_state" % fake_port)
        (work / "scraped.txt").write_text(metrics)
        (work / "state.json").write_text(state_text)
        copy_out("METRICS_OUT", work / "scraped.txt")
        copy_out("STATE_OUT", work / "state.json")
        copy_out("LOG_OUT", log)

        auth = json.loads(fetch("http://127.0.0.1:%d/_auth" % fake_port))
        checks = run_checks(json.loads(state_text), metrics, auth)
        for name, ok in checks:
            print(("ok   " if ok else "FAIL ") + name)
        if args.junit:
            write_junit(args.junit, checks)
        return 0 if all(ok for _, ok in checks) else 1
    finally:
        # SIGKILL: darkhttpd inside promlite takes SIGTERM on a thread that is
        # not the one that waits in select(), so imagepin stops only when the
        # next request arrives.
        for p in procs:
            if p.poll() is None:
                p.kill()
            p.wait()
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
