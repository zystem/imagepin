#!/usr/bin/env python3
"""Steps of the release workflow (.github/workflows/release.yml) that need more than one command.

  check --tag vX.Y.Z --notes FILE [--branch origin/main]
      Fails unless the tag is signed (an annotated tag with an SSH or PGP
      signature; the signature is not verified here, GitHub shows it as Verified
      when the key is registered), the tag is on the branch, the version of the tag equals the
      version in imagepin.nimble and the version and appVersion in
      helm/imagepin/Chart.yaml, and CHANGELOG.md has a non-empty section
      "## X.Y.Z - <date>". Writes that section to FILE (the release notes).
  chart --version X.Y.Z --registry oci://HOST/PATH --dist DIR
      Packages the chart into DIR, pushes it, and prints "digest=sha256:..."
      (also into $GITHUB_OUTPUT when that is set).
  sbom --image REF@DIGEST --out FILE
      Reads the SPDX SBOM that the image build attached to the image
      (docker buildx imagetools inspect) and writes it to FILE; fails when it
      is missing, is not SPDX JSON, or lists no package.

Exit code 0 on success, 1 on a failed check or command, 2 on bad arguments.
Needs git for check, helm for chart; python3 only otherwise.
"""
import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TAG = re.compile(r"^v(\d+\.\d+\.\d+)$")
SIGNATURES = ("-----BEGIN SSH SIGNATURE-----", "-----BEGIN PGP SIGNATURE-----")
DIGEST = re.compile(r"^Digest: (sha256:[0-9a-f]{64})$", re.M)


def fail(message):
    print("release: " + message, file=sys.stderr)
    return 1


def nimble_version(text):
    m = re.search(r'^version\s*=\s*"([^"]+)"', text, re.M)
    return m.group(1) if m else None


def chart_field(text, key):
    m = re.search(r'^%s:\s*"?([^"\s]+)"?\s*$' % re.escape(key), text, re.M)
    return m.group(1) if m else None


def changelog_section(text, version):
    """The lines under "## <version> - ..." up to the next "## ", stripped; "" when absent."""
    lines, on = [], False
    for line in text.splitlines():
        if line.startswith("## "):
            on = line == "## " + version or line.startswith("## %s " % version)
            continue
        if on:
            lines.append(line)
    return "\n".join(lines).strip()


def check(root, tag, notes, branch, run=subprocess.run):
    m = TAG.match(tag)
    if not m:
        return fail("the tag %r is not vX.Y.Z" % tag)
    version = m.group(1)
    errors = []
    nim = nimble_version((root / "imagepin.nimble").read_text())
    if nim != version:
        errors.append("imagepin.nimble has version %s, the tag %s" % (nim, tag))
    chart = (root / "helm/imagepin/Chart.yaml").read_text()
    for key in ("version", "appVersion"):
        value = chart_field(chart, key)
        if value != version:
            errors.append("helm/imagepin/Chart.yaml has %s %s, the tag %s" % (key, value, tag))
    changelog = root / "CHANGELOG.md"
    section = changelog_section(changelog.read_text(), version) if changelog.is_file() else ""
    if not section:
        errors.append("CHANGELOG.md has no section \"## %s - <date>\" with text" % version)
    if branch:
        r = run(["git", "merge-base", "--is-ancestor", tag + "^{commit}", branch], cwd=root)
        if r.returncode != 0:
            errors.append("%s is not on %s" % (tag, branch))
        r = run(["git", "cat-file", "tag", tag], cwd=root, capture_output=True, text=True)
        if r.returncode != 0:
            errors.append("%s is not an annotated tag (make it with git tag -s)" % tag)
        elif not any(m in r.stdout for m in SIGNATURES):
            errors.append("%s is not signed (make it with git tag -s)" % tag)
    for e in errors:
        fail(e)
    if errors:
        return 1
    Path(notes).write_text(section + "\n")
    print("release: %s checked, notes in %s" % (tag, notes))
    return 0


def chart(root, version, registry, dist, run=subprocess.run):
    dist = Path(dist)
    dist.mkdir(parents=True, exist_ok=True)
    r = run(["helm", "package", str(root / "helm/imagepin"), "--destination", str(dist)],
            capture_output=True, text=True)
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    if r.returncode != 0:
        return fail("helm package failed")
    package = dist / ("imagepin-%s.tgz" % version)
    if not package.is_file():
        return fail("%s was not made: is the chart version %s?" % (package, version))
    r = run(["helm", "push", str(package), registry], capture_output=True, text=True)
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    if r.returncode != 0:
        return fail("helm push failed")
    m = DIGEST.search(r.stdout + r.stderr)
    if not m:
        return fail("helm push did not print a digest")
    print("digest=" + m.group(1))
    out = os.environ.get("GITHUB_OUTPUT")
    if out:
        with open(out, "a") as f:
            f.write("digest=%s\n" % m.group(1))
    return 0


def sbom(image, out, run=subprocess.run):
    r = run(["docker", "buildx", "imagetools", "inspect", image, "--format", "{{ json .SBOM.SPDX }}"],
            capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stderr)
        return fail("docker buildx imagetools inspect failed")
    try:
        doc = json.loads(r.stdout)
    except ValueError:
        return fail("the SBOM of %s is not JSON (is it attached to the image?)" % image)
    if not isinstance(doc, dict) or not str(doc.get("spdxVersion", "")).startswith("SPDX-"):
        return fail("the SBOM of %s is not an SPDX document" % image)
    if not doc.get("packages"):
        return fail("the SBOM of %s lists no package" % image)
    out = Path(out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(doc, indent=1) + "\n")
    print("sbom: %d package(s) written to %s" % (len(doc["packages"]), out))
    return 0


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = parser.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("check")
    c.add_argument("--tag", required=True)
    c.add_argument("--notes", required=True)
    c.add_argument("--branch", default="origin/main", help='"" skips the branch check')
    h = sub.add_parser("chart")
    h.add_argument("--version", required=True)
    h.add_argument("--registry", required=True)
    h.add_argument("--dist", required=True)
    s = sub.add_parser("sbom")
    s.add_argument("--image", required=True)
    s.add_argument("--out", required=True)
    args = parser.parse_args(argv)
    if args.cmd == "sbom":
        return sbom(args.image, args.out)
    if args.cmd == "check":
        return check(ROOT, args.tag, args.notes, args.branch)
    return chart(ROOT, args.version, args.registry, args.dist)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
