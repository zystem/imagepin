## The Harbor login from an image pull secret that is mounted into the Pod as a
## file (`HARBOR_DOCKERCONFIG`: the `.dockerconfigjson` of a Secret of type
## `kubernetes.io/dockerconfigjson`; the chart mounts it from `harbor.pullSecret`
## or the first of `imagePullSecrets`). The kubelet reads the Secret and keeps
## the file up to date, so imagepin needs no right to read Secrets.

import std/[base64, os, strutils]
import yyjson

type
  PullAuth* = object
    header*: string   ## "Basic ...", "" when nothing was found
    error*: string    ## why nothing was found (never a value of the file)

func keyHost*(key: string): string =
  ## "https://harbor.example/project" -> "harbor.example"
  var k = key.strip()
  let scheme = k.find("://")
  if scheme >= 0:
    k = k[scheme + 3 .. ^1]
  k.split('/')[0].toLowerAscii

proc authFromDockerConfig*(config: string; hosts: seq[string]): string =
  ## The `Authorization` value for the first entry of `auths` whose host is one
  ## of `hosts`; "" when there is none or it has no login. Raises when `config`
  ## is not JSON.
  var doc = readJson(config)
  defer: doc.close()
  let auths = doc.root()["auths"]
  if not auths.isObject:
    return ""
  var wanted: seq[string]
  for h in hosts:
    wanted.add h.toLowerAscii
  for key, entry in auths.pairs:
    if keyHost($key) notin wanted:
      continue
    var login = entry.getStr("auth")
    if login.len > 0:
      try:
        login = decode(login)
      except ValueError:
        continue
    else:
      let user = entry.getStr("username")
      if user.len > 0:
        login = user & ":" & entry.getStr("password")
    if ':' in login and not login.startsWith(":"):
      return "Basic " & encode(login)
  ""

proc readPullAuth*(path: string; hosts: seq[string]): PullAuth =
  ## Never raises: a failure is in `error`, and the caller keeps what it had.
  ## A missing file is not a fault of the program: the Secret may not exist
  ## yet (the volume is optional), so the message says what to look at.
  if not fileExists(path):
    result.error = path & " does not exist: the Secret is missing or has no key .dockerconfigjson"
    return
  var config: string
  try:
    config = readFile(path)
  except CatchableError as e:
    result.error = path & " cannot be read: " & e.msg
    return
  try:
    result.header = authFromDockerConfig(config, hosts)
  except CatchableError:
    result.error = path & " is not JSON"
    return
  if result.header.len == 0:
    result.error = path & " has no login for " & hosts.join(", ")
