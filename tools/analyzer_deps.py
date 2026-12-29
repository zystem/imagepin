#!/usr/bin/env python3
"""Puts the nimble packages of imagepin into the folder that nim-analyzer.yml of zystem/ci mounts.

The shared workflow runs this file (`deps-script`) and reads the packages from the folder named by
the environment variable NIM_ANALYZER_DEPS, one folder for each package. The packages are the ones
that `nimble install --depsOnly` picks in CI, with the same pins of imagepin.nimble: the command runs
in the Nim image of the Dockerfile (its first FROM line, so there is one place for that pin), not
as root, with a copy of imagepin.nimble only.

usage: analyzer_deps.py   (NIM_ANALYZER_DEPS is set by the workflow; the current folder is the checkout)
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.dont_write_bytecode = True

FROM = re.compile(r"^FROM\s+(\S+)", re.MULTILINE)


def builder_image(dockerfile_text):
    """The image of the first FROM line (the Nim image the program is built in)."""
    m = FROM.search(dockerfile_text)
    if not m:
        raise SystemExit("no FROM line in the Dockerfile")
    image = m.group(1)
    if "@sha256:" not in image:
        raise SystemExit("the first FROM line is not pinned by digest: %s" % image)
    return image


def copy_packages(pkgs2, dest):
    """Copies each package folder of nimble's pkgs2 into dest; returns the names. Fails when there is none."""
    names = sorted(p.name for p in Path(pkgs2).iterdir() if p.is_dir())
    if not names:
        raise SystemExit("nimble installed no package into %s" % pkgs2)
    for n in names:
        shutil.copytree(Path(pkgs2) / n, Path(dest) / n)
    return names


def main():
    dest = os.environ.get("NIM_ANALYZER_DEPS", "")
    if not dest:
        raise SystemExit("NIM_ANALYZER_DEPS is not set")
    image = builder_image(Path("Dockerfile").read_text(encoding="utf-8"))
    with tempfile.TemporaryDirectory() as tmp:
        work, nimble = Path(tmp) / "w", Path(tmp) / "nimble"
        work.mkdir()
        nimble.mkdir()
        shutil.copy("imagepin.nimble", work / "imagepin.nimble")
        cmd = ["docker", "run", "--rm", "-u", "%d:%d" % (os.getuid(), os.getgid()), "-e", "HOME=/tmp",
               "-e", "NIMBLE_DIR=/nimble", "--tmpfs", "/tmp", "-v", "%s:/nimble" % nimble,
               "-v", "%s:/w:ro" % work, "-w", "/w", image, "nimble", "install", "--depsOnly", "-y"]
        print("+ " + " ".join(cmd), flush=True)
        if subprocess.run(cmd, check=False).returncode != 0:
            raise SystemExit("nimble install --depsOnly failed")
        names = copy_packages(nimble / "pkgs2", dest)
    print("packages: " + ", ".join(names))
    return 0


if __name__ == "__main__":
    sys.exit(main())
