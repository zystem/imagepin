# Package
version       = "0.2.3"
author        = "Andrii Zagriadskyi"
description   = "Pins the images that run in a Kubernetes cluster in Harbor, so retention keeps them"
license       = "MIT"

srcDir = "src"

bin = @["imagepin"]

# Dependencies

requires "nim >= 2.2.0"
requires "yyjson == 1.0.0"
requires "promlite == 0.2.0"
requires "https://github.com/zystem/nim-kubeclient#v0.2.0"
requires "unittest2 == 0.3.0"

# Tasks

task buildPinner, "Builds the release binary":
  mkDir "build"
  exec "nim c -d:release -d:ssl --threads:on --mm:orc --nimcache:build/nimcache --out:build/imagepin src/imagepin.nim"

task test, "Runs the tests and writes JUnit XML to build/test-results":
  mkDir "build/test-results"
  exec "nimble buildPinner"   # t_readme runs the binary
  for t in ["t_imageref", "t_kube", "t_harbor", "t_pullsecret", "t_pinner", "t_docs", "t_readme"]:
    exec "nim c -r -d:ssl --threads:on --mm:orc --path:src --nimcache:build/nimcache/" & t &
      " --out:build/" & t & " tests/" & t & ".nim --xml:build/test-results/" & t & ".xml"

task testAlerts, "Renders the alert rules of the chart and runs promtool's rule tests (needs helm, promtool, PyYAML)":
  mkDir "build/test-results"
  exec "python3 -I tests/alerts/run.py --junit build/test-results/alerts.xml"

task style, "Checks the Nim style guide: an identifier must be written as it was declared (--styleCheck:error) and an unused import is an error":
  var files = @["src/imagepin.nim"]
  for f in listFiles("tests"):
    if f.endsWith(".nim") and "/t_" in f:
      files.add f
  for f in listFiles("tests/fuzz"):
    if f.endsWith(".nim") and "/fuzz_" in f:
      files.add f
  for f in files:
    exec "nim check --styleCheck:error --warningAsError:UnusedImport --path:src -d:ssl --threads:on --mm:orc --hints:off " & f
