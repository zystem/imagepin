#!/usr/bin/env python3
"""Runs the real binary against a real Harbor, with a fake Kubernetes API that lists real digests,
and then runs a real Harbor retention policy to see that the pinned images survive it.

It creates the project PROJECT (default imagepin-test) in Harbor, fills it, and removes it at the end.
Use a Harbor for tests, never one that holds images that matter: the project is deleted.

Needs: build/imagepin (nimble buildPinner), python3 and crane (github.com/google/go-containerregistry).
Nothing is pulled from outside: the images, and the multi-arch indexes, are made in the Harbor itself.

Environment:
  HARBOR_PASSWORD  required (admin of the test Harbor)
  HARBOR_USERNAME  default admin
  HARBOR_API_URL   default http://127.0.0.1:8088/api/v2.0
  HARBOR_REGISTRY  default 127.0.0.1:8088 (host:port that crane pushes to; plain HTTP unless HARBOR_TLS=1)
  PROJECT          default imagepin-test
  FAKE_PORT, METRICS_PORT  default 18084, 18094 (below 32768)
  PIN_TAG          optional: the tag name to run with (default imagepin-harbortest)
  LOG_OUT          a file that gets a copy of the log of imagepin

Prints "ok   <check>" or "FAIL <check>", then what Harbor answered in the cases that the program has to
survive ("info <what>: <answer>"). Exit code 0, 1 (a check failed), 2 (cannot start). --junit FILE writes JUnit XML.
"""
import argparse
import base64
import io
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
CLUSTER = "harbortest"
HOST = "harbor.test"            # the registry host in the images of the fake cluster (HARBOR_REGISTRY_HOSTS)

API = os.environ.get("HARBOR_API_URL", "http://127.0.0.1:8088/api/v2.0").rstrip("/")
REGISTRY = os.environ.get("HARBOR_REGISTRY", "127.0.0.1:8088")
USER = os.environ.get("HARBOR_USERNAME", "admin")
PASSWORD = os.environ.get("HARBOR_PASSWORD", "")
PROJECT = os.environ.get("PROJECT", "imagepin-test")
FAKE_PORT = int(os.environ.get("FAKE_PORT", "18084"))
METRICS_PORT = int(os.environ.get("METRICS_PORT", "18094"))
AUTH = "Basic " + base64.b64encode((USER + ":" + PASSWORD).encode()).decode()

checks = []      # (name, ok)
infos = []       # (what, answer)


def check(name, ok):
    checks.append((name, bool(ok)))


def info(what, answer):
    infos.append((what, str(answer)))


def enc(s):
    return urllib.parse.quote(urllib.parse.quote(s, safe=""), safe="")


def harbor(method, path, body=None):
    """-> (status, parsed JSON or text)"""
    req = urllib.request.Request(API + path, method=method,
                                 data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Authorization": AUTH, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            text = r.read().decode()
            return r.status, (json.loads(text) if text else None)
    except urllib.error.HTTPError as e:
        text = e.read().decode()
        try:
            return e.code, json.loads(text)
        except ValueError:
            return e.code, text


def crane(*args):
    cmd = ["crane"] + list(args) + ([] if os.environ.get("HARBOR_TLS") else ["--insecure"])
    r = subprocess.run(cmd, capture_output=True, text=True, env=dict(os.environ, DOCKER_CONFIG=str(CRANE_CFG)))
    if r.returncode != 0:
        raise RuntimeError("crane %s: %s" % (" ".join(args[:2]), r.stderr.strip()[-300:]))
    return r.stdout.strip()


def push_image(work, repo, tag, text):
    """A one-layer image whose layer holds `text`: a distinct digest for a distinct text."""
    layer = work / ("%s-%s.tar" % (repo.replace("/", "_"), tag))
    with tarfile.open(layer, "w") as t:
        data = text.encode()
        ti = tarfile.TarInfo("id")
        ti.size, ti.mtime = len(data), 1
        t.addfile(ti, io.BytesIO(data))
    crane("append", "-f", str(layer), "-t", "%s/%s/%s:%s" % (REGISTRY, PROJECT, repo, tag))


def push_index(work, repo, tag, label):
    """A multi-arch index of two one-layer images (linux/amd64 and linux/arm64), made in Harbor itself."""
    full = "%s/%s/%s" % (REGISTRY, PROJECT, repo)
    parts = []
    for arch in ("amd64", "arm64"):
        part = "tmp-%s-%s" % (label, arch)
        push_image(work, repo, part, "%s-%s" % (label, arch))
        crane("mutate", "%s:%s" % (full, part), "--set-platform", "linux/" + arch, "-t", "%s:%s" % (full, part))
        parts.append((part, crane("digest", "%s:%s" % (full, part))))
    crane("index", "append", "-t", "%s:%s" % (full, tag), *sum((["-m", "%s:%s" % (full, p)] for p, _ in parts), []))
    for part, digest in parts:       # the children stay under the index, without a tag of their own
        harbor("DELETE", "/projects/%s/repositories/%s/artifacts/%s/tags/%s" % (PROJECT, enc(repo), digest, part))


def artifacts(repo, query=""):
    st, a = harbor("GET", "/projects/%s/repositories/%s/artifacts?with_tag=true&page_size=50%s" % (PROJECT, enc(repo), query))
    return a if st == 200 else []


def digest_of(repo, tag):
    st, a = harbor("GET", "/projects/%s/repositories/%s/artifacts/%s" % (PROJECT, enc(repo), tag))
    return a["digest"]


def tags_of(repo, digest):
    for a in artifacts(repo):
        if a["digest"] == digest:
            return [t["name"] for t in (a.get("tags") or [])]
    return []


PIN = os.environ.get("PIN_TAG") or "imagepin-" + CLUSTER   # the tag of the cluster: the same name in every repository


def make_robot(project):
    """A system-level robot with exactly the rights that docs/harbor-setup.md lists, for this project."""
    st, rs = harbor("GET", "/robots?q=" + urllib.parse.quote("name=imagepin-test") + "&page_size=50")
    for r in (rs if st == 200 and isinstance(rs, list) else []):
        if r["name"].endswith("imagepin-test"):
            harbor("DELETE", "/robots/%d" % r["id"])
    access = [{"resource": "repository", "action": "list"}, {"resource": "artifact", "action": "list"},
              {"resource": "artifact", "action": "read"},
              {"resource": "tag", "action": "create"}, {"resource": "tag", "action": "delete"}]
    st, r = harbor("POST", "/robots", {"name": "imagepin-test", "level": "system", "duration": -1, "disable": False,
                                        "permissions": [{"kind": "project", "namespace": project, "access": access}]})
    return (r["id"], r["name"], r["secret"]) if st == 201 else (None, None, "robot create answered %s: %s" % (st, r))


def clean_project():
    st, repos = harbor("GET", "/projects/%s/repositories?page_size=100" % PROJECT)
    if st == 200:
        for r in repos:
            harbor("DELETE", "/projects/%s/repositories/%s" % (PROJECT, enc(r["name"].split("/", 1)[1])))
        harbor("DELETE", "/projects/%s" % PROJECT)


def fake_kube(lists):
    """A Kubernetes API that answers the list calls of imagepin with `lists` (path -> items)."""
    class H(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def do_GET(self):
            path = self.path.split("?")[0]
            body = json.dumps({"metadata": {}, "items": lists.get(path, [])}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
    srv = ThreadingHTTPServer(("127.0.0.1", FAKE_PORT), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv


def container(name, image):
    return {"name": name, "image": image}


def write_junit(path, results, error=None):
    suite = ET.Element("testsuite", name="harbor", tests=str(len(results) + (1 if error else 0)),
                       failures=str(sum(1 for _, ok in results if not ok)), errors="1" if error else "0")
    for name, ok in results:
        case = ET.SubElement(suite, "testcase", classname="harbor", name=name)
        if not ok:
            ET.SubElement(case, "failure", message="check failed")
    if error:
        ET.SubElement(ET.SubElement(suite, "testcase", classname="harbor", name="the run"), "error", message=error)
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    root = ET.Element("testsuites")
    root.append(suite)
    ET.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)


def run_retention(project_id):
    rules = [
        {"disabled": False, "action": "retain", "template": "latestPushedK", "params": {"latestPushedK": 1},
         "tag_selectors": [{"kind": "doublestar", "decoration": "matches", "pattern": "**", "extras": json.dumps({"untagged": False})}],
         "scope_selectors": {"repository": [{"kind": "doublestar", "decoration": "repoMatches", "pattern": "**"}]}},
        {"disabled": False, "action": "retain", "template": "always", "params": {},
         "tag_selectors": [{"kind": "doublestar", "decoration": "matches", "pattern": "imagepin-*", "extras": json.dumps({"untagged": False})}],
         "scope_selectors": {"repository": [{"kind": "doublestar", "decoration": "repoMatches", "pattern": "**"}]}},
    ]
    st, r = harbor("POST", "/retentions", {"algorithm": "or", "rules": rules,
                                            "trigger": {"kind": "Schedule", "settings": {"cron": ""}, "references": {}},
                                            "scope": {"level": "project", "ref": project_id}})
    info("create the retention policy", st)
    if st not in (200, 201):
        return False
    st, pol = harbor("GET", "/projects/%d/metadatas/retention_id" % project_id)
    rid = pol.get("retention_id") if isinstance(pol, dict) else None
    st, r = harbor("POST", "/retentions/%s/executions" % rid, {"dry_run": False})
    info("start the retention run", st)
    ex = None
    for _ in range(60):
        st, ex = harbor("GET", "/retentions/%s/executions" % rid)
        if st == 200 and ex and ex[0].get("status") in ("Succeeded", "Failed", "Stopped"):
            break
        time.sleep(2)
    info("retention run status", (ex[0].get("status") if ex else None))
    if ex:
        st, tasks = harbor("GET", "/retentions/%s/executions/%s/tasks" % (rid, ex[0]["id"]))
        for t in (tasks or [])[:12] if isinstance(tasks, list) else []:
            info("retention task %s" % t.get("repository"), "%s retained=%s total=%s" % (t.get("status"), t.get("retained"), t.get("total")))
    return bool(ex) and ex[0].get("status") == "Success"


def main(argv):
    global CRANE_CFG
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--junit", metavar="FILE", help="also write the results as JUnit XML")
    args = parser.parse_args(argv)

    missing = [t for t in ("crane",) if shutil.which(t) is None]
    if not (ROOT / "build" / "imagepin").is_file():
        missing.append("build/imagepin (nimble buildPinner)")
    if not PASSWORD:
        missing.append("HARBOR_PASSWORD")
    if missing:
        print("cannot run, missing: " + ", ".join(missing), file=sys.stderr)
        return 2
    for port in (FAKE_PORT, METRICS_PORT):
        with socket.socket() as s:
            s.settimeout(0.5)
            if s.connect_ex(("127.0.0.1", port)) == 0:
                print("port %d is in use: set FAKE_PORT and METRICS_PORT" % port, file=sys.stderr)
                return 2
    st, sysinfo = harbor("GET", "/systeminfo")
    if st != 200:
        print("Harbor at %s answered %s" % (API, st), file=sys.stderr)
        return 2
    info("Harbor version", sysinfo.get("harbor_version"))

    work = Path(tempfile.mkdtemp(prefix="imagepin-harbor-"))
    CRANE_CFG = work / "docker-config"
    CRANE_CFG.mkdir()
    procs = []
    srv = None
    error = None
    robot_id = None
    try:
        crane_login = subprocess.run(["crane", "auth", "login", REGISTRY, "-u", USER, "--password-stdin"] +
                                     ([] if os.environ.get("HARBOR_TLS") else ["--insecure"]),
                                     input=PASSWORD, capture_output=True, text=True, env=dict(os.environ, DOCKER_CONFIG=str(CRANE_CFG)))
        if crane_login.returncode != 0:
            print("crane login failed: " + crane_login.stderr.strip(), file=sys.stderr)
            return 2

        clean_project()
        st, _ = harbor("POST", "/projects", {"project_name": PROJECT, "public": False})
        if st != 201:
            print("cannot create the project %s: %s" % (PROJECT, st), file=sys.stderr)
            return 2
        st, p = harbor("GET", "/projects/%s" % PROJECT)
        project_id = p["project_id"]

        # --- images -------------------------------------------------------------------------------------
        push_image(work, "job", "7", "job")
        push_image(work, "idle", "3", "idle")
        push_image(work, "old", "1", "old")
        push_image(work, "up", "1", "up-1")                  # the workload moves from 1 to 2: the tag has to follow
        time.sleep(2.2)
        push_image(work, "up", "2", "up-2")
        push_image(work, "two", "a", "two-a")                # two images of one repository run at once
        time.sleep(2.2)
        push_image(work, "two", "b", "two-b")
        push_index(work, "web", "1.0", "web10")                          # a multi-arch index
        for v in (1, 2, 3):                                                   # pushed one after the other
            push_image(work, "ret", "v%d" % v, "ret-%d" % v)           # v1 will be pinned, the cluster runs it
            push_image(work, "ctrl", "c%d" % v, "ctrl-%d" % v)         # the same without a pin: the control
            time.sleep(2.2)
        push_index(work, "web", "2.0", "web20")                          # a newer index of the same repository
        d = {n: digest_of(r, t) for n, (r, t) in {
            "web": ("web", "1.0"), "job": ("job", "7"), "idle": ("idle", "3"), "old": ("old", "1"),
            "ret1": ("ret", "v1"), "ret2": ("ret", "v2"), "ret3": ("ret", "v3"), "web2": ("web", "2.0"),
            "up1": ("up", "1"), "up2": ("up", "2"), "twoa": ("two", "a"), "twob": ("two", "b")}.items()}
        web = [a for a in artifacts("web") if a["digest"] == d["web"]][0]
        check("the index of two platforms is a multi-arch index", len(web.get("references") or []) == 2)
        # the pin of this cluster in a repository that the cluster does not use any more
        st, _ = harbor("POST", "/projects/%s/repositories/old/artifacts/%s/tags" % (PROJECT, d["old"]), {"name": PIN})
        check("a stale pin was put in the repository that is not used", st == 201)
        # the pin on the old image of a repository whose workload has been updated
        st, _ = harbor("POST", "/projects/%s/repositories/up/artifacts/%s/tags" % (PROJECT, d["up1"]), {"name": PIN})
        check("the pin was put on the image before the update", st == 201)

        robot_id, robot_name, robot_secret = make_robot(PROJECT)
        check("a robot with only the documented rights can be made", robot_id is not None)
        if robot_id is None:
            info("robot", robot_secret)
            return 1

        # --- the fake cluster: what runs, with real digests -----------------------------------------------
        def ref(repo, tag):
            return "%s/%s/%s:%s" % (HOST, PROJECT, repo, tag)
        lists = {
            "/api/v1/pods": [{"metadata": {"namespace": "app", "name": "web-1"},
                              "spec": {"containers": [container("c0", ref("web", "1.0")), container("c1", "docker.io/library/nginx:1.27")]},
                              "status": {"containerStatuses": [
                                  {"name": "c0", "imageID": "%s/%s/web@%s" % (HOST, PROJECT, d["web"])},
                                  {"name": "c1", "imageID": "docker.io/library/nginx@sha256:" + "9" * 64}]}}],
            "/apis/batch/v1/cronjobs": [
                {"metadata": {"namespace": "app", "name": "nightly"}, "spec": {"jobTemplate": {"spec": {"template": {
                    "spec": {"containers": [container("c0", ref("job", "7"))]}}}}}},
                {"metadata": {"namespace": "app", "name": "two-b"}, "spec": {"jobTemplate": {"spec": {"template": {
                    "spec": {"containers": [container("c0", ref("two", "b"))]}}}}}}],
            "/apis/apps/v1/deployments": [
                {"metadata": {"namespace": "app", "name": "idle"}, "spec": {"template": {"spec": {"containers": [container("c0", ref("idle", "3"))]}}}},
                {"metadata": {"namespace": "app", "name": "retained"}, "spec": {"template": {"spec": {"containers": [container("c0", ref("ret", "v1"))]}}}},
                {"metadata": {"namespace": "app", "name": "up"}, "spec": {"template": {"spec": {"containers": [container("c0", ref("up", "2"))]}}}},
                {"metadata": {"namespace": "app", "name": "two-a"}, "spec": {"template": {"spec": {"containers": [container("c0", ref("two", "a"))]}}}}],
        }
        srv = fake_kube(lists)

        env = dict(os.environ, CLUSTER_NAME=CLUSTER, KUBE_API_URL="http://127.0.0.1:%d" % FAKE_PORT,
                   HARBOR_API_URL=API, HARBOR_USERNAME=robot_name, HARBOR_PASSWORD=robot_secret, HARBOR_REGISTRY_HOSTS=HOST,
                   EXPORTER_PORT=str(METRICS_PORT), BIND_ADDRESS="127.0.0.1", PROM_LITE_DATA_DIR=str(work),
                   REFRESH_INTERVAL_SECONDS="1", UNPIN_AFTER_SECONDS="1", SWEEP_INTERVAL_SECONDS="1")
        log = work / "imagepin.log"
        with open(log, "w") as logf:
            pinner = subprocess.Popen([str(ROOT / "build" / "imagepin")], env=env, stdout=logf, stderr=subprocess.STDOUT)
        procs.append(pinner)
        metrics = ""
        deadline = time.monotonic() + 60
        while time.monotonic() < deadline and pinner.poll() is None:
            try:
                with urllib.request.urlopen("http://127.0.0.1:%d/metrics" % METRICS_PORT, timeout=2) as r:
                    metrics = r.read().decode()
                if re.search(r"^imagepin_cycles_total ([3-9]|[1-9][0-9]+)", metrics, re.M):
                    break
            except OSError:
                pass
            time.sleep(0.5)
        if not re.search(r"^imagepin_cycles_total ([3-9]|[1-9][0-9]+)", metrics, re.M):
            print("imagepin did not finish 3 cycles; its log:\n" + log.read_text(), file=sys.stderr)
            error = "no 3 cycles"
            return 1

        def metric(name):
            m = re.search(r"^%s (\S+)$" % name, metrics, re.M)
            return float(m.group(1)) if m else None

        # --- what imagepin did to a real Harbor -------------------------------------------------------------
        check("the multi-arch index is pinned", PIN in tags_of("web", d["web"]))
        check("the CronJob image is pinned", PIN in tags_of("job", d["job"]))
        check("the scaled-to-zero Deployment image is pinned", PIN in tags_of("idle", d["idle"]))
        check("the image kept for the retention run is pinned", PIN in tags_of("ret", d["ret1"]))
        check("the pin moved with the update", PIN not in tags_of("up", d["up1"]) and PIN in tags_of("up", d["up2"]))
        check("of two images of one repository, the one pushed first carries the pin",
              PIN in tags_of("two", d["twoa"]) and PIN not in tags_of("two", d["twob"]))
        check("the pin of the repository that is not used is removed", PIN not in tags_of("old", d["old"]))
        check("the original tags are kept", "1.0" in tags_of("web", d["web"]) and "1" in tags_of("old", d["old"])
              and "1" in tags_of("up", d["up1"]) and "2" in tags_of("up", d["up2"]))
        check("images that the cluster does not use get no pin", not any(
            PIN in tags_of("ret", d[k]) for k in ("ret2", "ret3")) and PIN not in tags_of("web", d["web2"]))
        check("the pins were added once, and one moved", metric("imagepin_pins_created_total") == 5 and metric("imagepin_pins_moved_total") == 1)
        check("one pin was removed", metric("imagepin_pins_removed_total") == 1)
        check("the second image of a repository is counted as unpinned", metric("imagepin_images_unpinned") == 1)
        check("nothing is missing and nothing failed", metric("imagepin_images_missing") == 0 and metric("imagepin_images_failed") == 0)
        check("all sources up", all(float(v) == 1 for v in re.findall(r"^imagepin_source_up\{[^}]*\} (\S+)$", metrics, re.M)))
        listed = {(a["digest"]) for a in artifacts("web", "&q=" + urllib.parse.quote("tags=~" + PIN))}
        check("the filter q=tags=~<the pin tag> finds the pinned index and only it", listed == {d["web"]})

        # --- what Harbor answers where imagepin has to cope ---------------------------------------------------
        base = "/projects/%s/repositories/web/artifacts/" % PROJECT
        st, r = harbor("POST", base + d["web"] + "/tags", {"name": PIN})
        info("the same tag again on the same artifact", "%s %s" % (st, (r or {}).get("errors", [{}])[0].get("code") if isinstance(r, dict) else r))
        check("adding a tag that is already there is a 409", st == 409)
        st, r = harbor("POST", base + d["web2"] + "/tags", {"name": PIN})
        info("the same tag on another artifact of the repository", st)
        check("the same tag on another artifact is a 409, not a move", st == 409 and PIN in tags_of("web", d["web"]))
        child = web["references"][0]["child_digest"]
        st, r = harbor("POST", base + child + "/tags", {"name": "imagepin-probe-child"})
        info("a tag on a child manifest of an index", st)
        check("a child manifest of an index takes a tag", st == 201)
        st, r = harbor("DELETE", base + child + "/tags/imagepin-probe-child")
        st2, r2 = harbor("DELETE", base + child + "/tags/imagepin-probe-child")
        info("delete a tag that is gone", st2)
        check("deleting a tag that is gone is a 404", st == 200 and st2 == 404)

        # --- the retention run ----------------------------------------------------------------------------------
        for repo in ("ret", "web"):
            for art in artifacts(repo):
                if art["digest"] in d.values():
                    info("before retention, %s %s" % (repo, art["digest"][7:19]),
                         "pushed %s; tags %s" % (art.get("push_time"), [(t["name"], t.get("push_time")) for t in (art.get("tags") or [])]))
        ok = run_retention(project_id)
        check("the retention run finished", ok)
        def kept(repo):
            return {t for a in artifacts(repo) for t in [x["name"] for x in (a.get("tags") or [])]}
        check("retention kept the pinned old image (the point of the program)", "v1" in kept("ret"))
        check("retention removed the image that had no pin (so it did run)", "v2" not in kept("ret"))
        check("control, no pins: latestPushedK=1 keeps the newest image and only it", kept("ctrl") == {"c3"})
        # What the pins cost. The time that Harbor takes as "pushed" for latestPushedK is the time that
        # the newest tag of the artifact was created, and the pin is created now, so the old pinned
        # image looks like the newest push and takes the slot of the one that really is.
        check("a pin counts as a push: the pinned old image took the slot of the newest (documented)", "v3" not in kept("ret"))
        check("the same for the pinned multi-arch index: it kept its slot against a newer one", "1.0" in kept("web") and "2.0" not in kept("web"))
        st, art = harbor("GET", "/projects/%s/repositories/web/artifacts/%s" % (PROJECT, d["web"]))
        info("after retention, the repository with two images in use keeps", sorted(kept("two")))
        check("the image of a repository that could not get the pin was removed by retention (the cost of one tag per repository)",
              "a" in kept("two") and "b" not in kept("two"))
        check("the children of the pinned index are still there", st == 200 and len(art.get("references") or []) == len(web["references"]))
        return 0 if all(ok for _, ok in checks) else 1
    except Exception as e:     # a failure of the harness is not a pass
        error = "%s: %s" % (type(e).__name__, e)
        print("the run stopped: " + error, file=sys.stderr)
        return 1
    finally:
        for name, ok in checks:
            print(("ok   " if ok else "FAIL ") + name)
        for what, answer in infos:
            print("info %s: %s" % (what, answer))
        if args.junit:
            write_junit(args.junit, checks, error)
        for p in procs:
            if p.poll() is None:
                p.kill()
            p.wait()
        if os.environ.get("LOG_OUT") and (work / "imagepin.log").exists():
            shutil.copyfile(work / "imagepin.log", os.environ["LOG_OUT"])
        if srv:
            srv.shutdown()
        try:
            if robot_id is not None:
                harbor("DELETE", "/robots/%d" % robot_id)
            clean_project()
        except Exception:
            pass
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
