#!/usr/bin/env python3
"""A fake Kubernetes API and a fake Harbor on one port, for tests/e2e/run.py.
Standard library only. GET /_state returns the tags of every artifact."""
import base64, json, sys, urllib.parse
from http.server import BaseHTTPRequestHandler, HTTPServer

D = lambda n: "sha256:" + format(n, "04x") * 16
HOST = "harbor.test"

# The login of Harbor is only in the docker config file that run.py writes (the same login there):
# Harbor answers 401 to any other request.
LOGIN = "robot$imagepin:s3cret"
AUTH = {"ok": 0, "denied": 0}
B64 = lambda s: base64.b64encode(s.encode()).decode()

# project/repo -> list of {digest, push_time, tags}
HARBOR = {
    "team/web":  [{"digest": D(1), "push_time": "2026-01-01T00:00:00.000Z", "tags": ["1.0"]}],
    "team/job":  [{"digest": D(2), "push_time": "2026-01-01T00:00:00.000Z", "tags": ["7"]}],
    "team/idle": [{"digest": D(3), "push_time": "2026-01-01T00:00:00.000Z", "tags": ["3"]}],
    # a repository that the cluster does not use any more, with the tag of this cluster: removed after the grace time
    "team/old":  [{"digest": D(4), "push_time": "2026-01-01T00:00:00.000Z", "tags": ["1", "imagepin-e2e"]}],
    # the workload was updated from 1 to 2: the tag is on 1 and must move to 2
    "team/up":   [{"digest": D(5), "push_time": "2026-01-01T00:00:00.000Z", "tags": ["1", "imagepin-e2e"]},
                  {"digest": D(6), "push_time": "2026-02-01T00:00:00.000Z", "tags": ["2"]}],
    # two images of one repository run at once: the tag goes to the one pushed first
    "team/two":  [{"digest": D(7), "push_time": "2026-01-01T00:00:00.000Z", "tags": ["a"]},
                  {"digest": D(8), "push_time": "2026-02-01T00:00:00.000Z", "tags": ["b"]}],
}

def container(name, image):
    return {"name": name, "image": image}

def tmpl(images):
    return {"containers": [container("c%d" % i, im) for i, im in enumerate(images)]}

PODS = [{
    "metadata": {"namespace": "app", "name": "web-1"},
    "spec": tmpl([HOST + "/team/web:1.0", "docker.io/library/nginx:1.27"]),
    "status": {"containerStatuses": [
        {"name": "c0", "imageID": HOST + "/team/web@" + D(1)},
        {"name": "c1", "imageID": "docker.io/library/nginx@" + D(99)}]},
}]
LISTS = {
    "/api/v1/pods": PODS,
    "/apis/apps/v1/deployments": [
        {"metadata": {"namespace": "app", "name": "idle"}, "spec": {"template": {"spec": tmpl([HOST + "/team/idle:3"])}}},
        {"metadata": {"namespace": "app", "name": "up"}, "spec": {"template": {"spec": tmpl([HOST + "/team/up:2"])}}},
        {"metadata": {"namespace": "app", "name": "two-a"}, "spec": {"template": {"spec": tmpl([HOST + "/team/two:a"])}}}],
    "/apis/batch/v1/cronjobs": [
        {"metadata": {"namespace": "app", "name": "nightly"},
         "spec": {"jobTemplate": {"spec": {"template": {"spec": tmpl([HOST + "/team/job:7"])}}}}},
        {"metadata": {"namespace": "app", "name": "two-b"},
         "spec": {"jobTemplate": {"spec": {"template": {"spec": tmpl([HOST + "/team/two:b"])}}}}}],
}

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass

    def send(self, code, obj=None):
        body = json.dumps(obj if obj is not None else {}).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def find(self, key, ref):
        for a in HARBOR.get(key, []):
            if a["digest"] == ref or ref in a["tags"]:
                return a

    def route(self, method):
        u = urllib.parse.urlparse(self.path)
        path = u.path
        n = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(n) if n else b""
        if path == "/_state":
            return self.send(200, HARBOR)
        if path == "/_auth":
            return self.send(200, AUTH)
        if path.startswith("/api/v2.0/"):
            if self.headers.get("Authorization") != "Basic " + B64(LOGIN):
                AUTH["denied"] += 1
                return self.send(401, {"errors": [{"code": "UNAUTHORIZED", "message": "unauthorized"}]})
            AUTH["ok"] += 1
        if path in LISTS and method == "GET":
            return self.send(200, {"metadata": {}, "items": LISTS[path]})
        if path.startswith("/apis/") or path.startswith("/api/v1/"):
            return self.send(200, {"metadata": {}, "items": []})
        seg = [urllib.parse.unquote(s) for s in path.strip("/").split("/")]
        # api/v2.0/projects/<p>/repositories/<repo twice encoded>/artifacts/<ref>[/tags[/<tag>]]
        if seg[:3] == ["api", "v2.0", "projects"] and len(seg) == 4 + 1 and seg[4] == "repositories":
            return self.send(200, [{"name": k} for k in HARBOR if k.startswith(seg[3] + "/")])
        if seg[:3] == ["api", "v2.0", "projects"] and len(seg) >= 7 and seg[4] == "repositories":
            key = seg[3] + "/" + urllib.parse.unquote(seg[5])
            if seg[6] != "artifacts":
                return self.send(400)
            if len(seg) == 7:
                q = urllib.parse.parse_qs(u.query).get("q", [""])[0].replace("tags=~", "")
                return self.send(200, [{"digest": a["digest"], "push_time": a["push_time"], "tags": [{"name": t} for t in a["tags"]]}
                                       for a in HARBOR.get(key, []) if any(t.startswith(q) for t in a["tags"])])
            a = self.find(key, seg[7])
            if a is None:
                return self.send(404)
            if len(seg) == 8 and method == "GET":
                return self.send(200, {"digest": a["digest"], "push_time": a["push_time"], "tags": [{"name": t} for t in a["tags"]]})
            if len(seg) == 9 and method == "POST":
                name = json.loads(body)["name"]
                if any(name in x["tags"] for x in HARBOR[key]):     # as Harbor 2.15: a tag name is on one artifact, 409
                    return self.send(409, {"errors": [{"code": "CONFLICT", "message": "tag %s already exists" % name}]})
                a["tags"].append(name)
                return self.send(201)
            if len(seg) == 10 and method == "DELETE":
                a["tags"].remove(seg[9])
                return self.send(200)
        self.send(400, {"unexpected": method + " " + self.path})

    def do_GET(self): self.route("GET")
    def do_POST(self): self.route("POST")
    def do_DELETE(self): self.route("DELETE")

if __name__ == "__main__":
    HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
