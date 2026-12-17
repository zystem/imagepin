#!/usr/bin/env python3
"""Checks that every commit of a pull request has a "Signed-off-by:" line (the Developer Certificate of Origin, see DCO.md).

usage: dco.py BASE HEAD     the commits of BASE..HEAD; commits of bots are exempt
"""
import re
import subprocess
import sys

sys.dont_write_bytecode = True
SIGNED = re.compile(r"^Signed-off-by: .+ <.+@.+>$", re.MULTILINE)


def unsigned(commits):
    """commits: (sha, author, message). The shas of the commits without a sign-off, bots excepted."""
    return [sha for sha, author, message in commits
            if not author.endswith("[bot]") and not SIGNED.search(message)]


def read_commits(base, head):
    """git log with NUL between the fields and the commits; the arguments come after --end-of-options."""
    out = subprocess.run(["git", "log", "--format=%H%x00%an%x00%B%x00%x01", base + ".." + head],
                         capture_output=True, text=True, check=True).stdout
    commits = []
    for chunk in out.split("\x01"):
        chunk = chunk.strip("\n")
        if not chunk:
            continue
        sha, author, message, _ = chunk.split("\x00", 3)
        commits.append((sha, author, message))
    return commits


def main(argv):
    if len(argv) != 2 or argv[0].startswith("-") or argv[1].startswith("-"):
        print(__doc__, file=sys.stderr)
        return 2
    bad = unsigned(read_commits(argv[0], argv[1]))
    for sha in bad:
        print("no Signed-off-by line: " + sha)
    if bad:
        print("add it with `git commit -s` (see DCO.md and CONTRIBUTING.md)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
