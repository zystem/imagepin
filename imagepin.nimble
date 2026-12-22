# Package
version       = "0.2.5"
author        = "Andrii Zagriadskyi"
description   = "Pins the images that run in a Kubernetes cluster in Harbor, so retention keeps them"
license       = "MIT"

srcDir = "src"

bin = @["imagepin"]

# Dependencies

requires "nim >= 2.2.0"
requires "yyjson == 1.0.1"
requires "promlite == 0.2.0"
requires "https://github.com/zystem/nim-kubeclient#v0.2.0"
requires "unittest2 == 0.3.0"

# Tasks

proc quoted(s: string): string = "'" & s.replace("'", "'\\''") & "'"

task buildPinner, "Builds the release binary (honors CC, CFLAGS and LDFLAGS from the environment, and keeps debug information when CFLAGS asks for it)":
  mkDir "build"
  var extra = ""
  if getEnv("CC").len > 0:
    extra &= " --gcc.exe:" & quoted(getEnv("CC")) & " --gcc.linkerexe:" & quoted(getEnv("CC"))
  if getEnv("CFLAGS").len > 0:
    extra &= " --passC:" & quoted(getEnv("CFLAGS"))
  if getEnv("LDFLAGS").len > 0:
    extra &= " --passL:" & quoted(getEnv("LDFLAGS"))
  exec "nim c -d:release -d:ssl --threads:on --mm:orc --nimcache:build/nimcache --out:build/imagepin" & extra & " src/imagepin.nim"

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
