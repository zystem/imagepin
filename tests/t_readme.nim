import std/sequtils
## The try-it of the README is run, and its output is compared with the page.

import unittest2
import std/[os, osproc, strutils]

const Root = currentSourcePath().parentDir.parentDir

suite "readme":
  test "the try-it prints what the README shows":
    check fileExists(Root / "build" / "imagepin")    # nimble buildPinner
    let readme = readFile(Root / "README.md")
    let a = readme.find("<!-- tryit-output -->")
    let b = readme.find("<!-- /tryit-output -->")
    check a >= 0 and b > a
    var shown = readme[a ..< b].splitLines()
    shown = shown[1 .. ^1]                                  # the marker line
    shown = shown.filterIt(it.len > 0 and not it.startsWith("```"))
    let (output, code) = execCmdEx(Root / "tests" / "e2e" / "run.sh")
    check code == 0
    check output.strip().splitLines() == shown
