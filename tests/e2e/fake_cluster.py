#!/usr/bin/env python3
"""A fake Kubernetes API and a fake Harbor on one port, for tests/e2e/run.sh.
Standard library only. GET /_state returns the tags of every artifact."""
import json, sys, urllib.parse
from http.server import BaseHTTPRequestHandler, HTTPServer

D = lambda n: "sha256:" + format(n, "04x") * 16
HOST = "harbor.test"

# project/repo -> list of {digest, tags}
HARBOR = {
    "team/web":  [{"digest": D(1), "tags": ["1.0"]}],
    "team/job":  [{"digest": D(2), "tags": ["7"]}],
    "team/idle": [{"digest": D(3), "tags": ["3"]}],
    "team/old":  [{"digest": D(4), "tags": ["1", "imagepin-e2e-" + D(4)[7:19]]}],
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
    "/apis/apps/v1/deployments": [{"metadata": {"namespace": "app", "name": "idle"},
                                    "spec": {"template": {"spec": tmpl([HOST + "/team/idle:3"])}}}],
    "/apis/batch/v1/cronjobs": [{"metadata": {"namespace": "app", "name": "nightly"},
                                  "spec": {"jobTemplate": {"spec": {"template": {"spec": tmpl([HOST + "/team/job:7"])}}}}}],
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
                return self.send(200, [{"digest": a["digest"], "tags": [{"name": t} for t in a["tags"]]}
                                       for a in HARBOR.get(key, []) if any(t.startswith(q) for t in a["tags"])])
            a = self.find(key, seg[7])
            if a is None:
                return self.send(404)
            if len(seg) == 8 and method == "GET":
                return self.send(200, {"digest": a["digest"], "tags": [{"name": t} for t in a["tags"]]})
            if len(seg) == 9 and method == "POST":
                a["tags"].append(json.loads(body)["name"])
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
