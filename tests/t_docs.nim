## The docs must say what the program does: a setting, a metric or an alert
## that has no line in its page fails the test.

import unittest2
import std/[os, strutils, sets]
import kubeclient

const Root = currentSourcePath().parentDir.parentDir

proc read(path: string): string =
  readFile(Root / path)

proc literalsOf(text, startsWith: string): HashSet[string] =
  ## every "…" literal in `text` that starts with `startsWith`
  var i = 0
  while true:
    let a = text.find('"', i)
    if a < 0: break
    let b = text.find('"', a + 1)
    if b < 0: break
    let lit = text[a + 1 ..< b]
    if lit.startsWith(startsWith) and lit.allCharsInSet({'a'..'z', 'A'..'Z', '0'..'9', '_'}):
      result.incl lit
    i = b + 1

proc kubeclientMessage(): string =
  ## what inClusterConfig says outside a cluster: imagepin prints it
  let saved = getEnv("KUBERNETES_SERVICE_HOST")
  delEnv("KUBERNETES_SERVICE_HOST")
  defer:
    if saved.len > 0: putEnv("KUBERNETES_SERVICE_HOST", saved)
  try:
    discard inClusterConfig()
  except KubeError as e:
    return e.msg

suite "docs":
  let reference = read("docs/reference.md")
  let troubleshooting = read("docs/troubleshooting.md")

  test "every environment variable is in the reference":
    var names = initHashSet[string]()
    for line in read("src/imagepin.nim").splitLines():
      if "getEnv(" in line or "envInt(" in line or "envBool(" in line or
          "csv(" in line or "existsEnv(" in line:
        for n in literalsOf(line, ""):
          if n.len > 3 and n == n.toUpperAscii():
            names.incl n
    # read inside kubeclient (`inClusterConfig`), not in imagepin.nim
    names.incl "KUBERNETES_SERVICE_HOST"
    names.incl "KUBERNETES_SERVICE_PORT"
    check names.len >= 20
    for n in names:
      checkpoint n
      check ("`" & n & "`") in reference

  test "every metric is in the reference":
    let names = literalsOf(read("src/imagepin/pinner.nim"), "imagepin_")
    check names.len >= 20
    for n in names:
      checkpoint n
      check ("`" & n & "`") in reference

  test "every alert is in the reference and has a troubleshooting section":
    var alerts: seq[string]
    for line in read("helm/imagepin/templates/prometheusrule.yaml").splitLines():
      let s = line.strip()
      if s.startsWith("- alert: "):
        alerts.add s["- alert: ".len .. ^1]
    check alerts.len >= 7
    for a in alerts:
      checkpoint a
      check ("`" & a & "`") in reference
      if a != "ImagePinDryRun":
        check ("### " & a) in troubleshooting

  test "every source name is in the reference":
    for s in ["pods", "deployments", "statefulsets", "daemonsets", "replicasets",
        "jobs", "cronjobs"]:
      check s in reference

  test "every startup and cycle message is in the troubleshooting page":
    for fragment in ["CLUSTER_NAME is required", "HARBOR_API_URL env variable is required",
        "KUBERNETES_SERVICE_HOST is not set", "cannot set up TLS", "cannot list",
        "not in Harbor", "has no project in its name", "sweep skipped",
        "dry run: would add tag"]:
      checkpoint fragment
      check fragment in troubleshooting
      check fragment in (read("src/imagepin.nim") & read("src/imagepin/pinner.nim") &
        kubeclientMessage())
