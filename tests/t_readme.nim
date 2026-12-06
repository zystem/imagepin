import std/sequtils
## The try-it of the README is run, and its output is compared with the page.

import unittest2
import std/[os, osproc, strutils, xmlparser, xmltree]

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
    let xmlFile = Root / "build" / "e2e" / "e2e.xml"
    removeFile xmlFile
    let (output, code) = execCmdEx("python3 -I " & quoteShell(Root / "tests" / "e2e" / "run.py") &
      " --junit " & quoteShell(xmlFile))
    check code == 0
    check output.strip().splitLines() == shown
    # the verdict is also read from the XML that the run wrote, not from its text
    check fileExists(xmlFile)
    let suite = loadXml(xmlFile).child("testsuite")
    check suite != nil
    let cases = suite.findAll("testcase")
    check cases.len == shown.len
    for c in cases:
      checkpoint c.attr("name")
      check c.child("failure") == nil
      check c.child("error") == nil
