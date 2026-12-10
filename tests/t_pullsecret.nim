import unittest2
import std/[base64, os, strutils, json]
import ../src/imagepin/pullsecret

proc dockerConfig(entries: openArray[(string, string)]): string =
  ## entries: (key of auths, user:password)
  var auths = newJObject()
  for (key, login) in entries:
    auths[key] = %*{"auth": encode(login)}
  $(%*{"auths": auths})

const
  Hosts = @["harbor.example"]

func basic(login: string): string = "Basic " & encode(login)

suite "the host of an auths key":
  test "scheme, path and case are dropped":
    check keyHost("harbor.example") == "harbor.example"
    check keyHost("https://harbor.example") == "harbor.example"
    check keyHost("https://Harbor.Example/v2/") == "harbor.example"
    check keyHost("harbor.example:8443/project") == "harbor.example:8443"

suite "the login in a dockerconfigjson":
  test "auth is base64 of user:password":
    check authFromDockerConfig(dockerConfig({"https://harbor.example": "robot$x:pw"}), Hosts) ==
      basic("robot$x:pw")

  test "username and password fields are used when there is no auth":
    let config = """{"auths":{"harbor.example":{"username":"u","password":"p"}}}"""
    check authFromDockerConfig(config, Hosts) == basic("u:p")

  test "the entry of another host is not used":
    check authFromDockerConfig(dockerConfig({"https://other.example": "a:b"}), Hosts) == ""

  test "the right entry is taken among several":
    check authFromDockerConfig(dockerConfig({"https://other.example": "a:b",
      "harbor.example": "right:one"}), Hosts) == basic("right:one")

  test "an entry without a login, with a bad base64, or without a password is skipped":
    check authFromDockerConfig("""{"auths":{"harbor.example":{}}}""", Hosts) == ""
    check authFromDockerConfig("""{"auths":{"harbor.example":{"auth":"!!!"}}}""", Hosts) == ""
    check authFromDockerConfig(dockerConfig({"harbor.example": "nopassword"}), Hosts) == ""
    check authFromDockerConfig("{}", Hosts) == ""

  test "a password may contain a colon":
    check authFromDockerConfig(dockerConfig({"harbor.example": "u:p:q"}), Hosts) == basic("u:p:q")

suite "reading the mounted file":
  let dir = getTempDir() / "imagepin-t-pullsecret"
  createDir(dir)
  proc put(name, content: string): string =
    result = dir / name
    writeFile(result, content)

  test "a good file gives the login and no error":
    let r = readPullAuth(put("good", dockerConfig({"https://harbor.example": "robot:pw"})), Hosts)
    check r.header == basic("robot:pw")
    check r.error == ""

  test "a missing file says what to look at":
    let r = readPullAuth(dir / "absent", Hosts)
    check r.header == ""
    check ".dockerconfigjson" in r.error
    check "absent" in r.error

  test "a file that is not JSON is an error, not a crash":
    let r = readPullAuth(put("bad", "not json"), Hosts)
    check r.header == ""
    check "not JSON" in r.error

  test "a file without a login for the host names the host":
    let r = readPullAuth(put("other", dockerConfig({"other.example": "x:y"})), Hosts)
    check r.header == ""
    check "harbor.example" in r.error

  test "the file is read every time: a rotated login is followed":
    let path = put("rotated", dockerConfig({"harbor.example": "old:pw"}))
    check readPullAuth(path, Hosts).header == basic("old:pw")
    writeFile(path, dockerConfig({"harbor.example": "new:pw"}))
    check readPullAuth(path, Hosts).header == basic("new:pw")

  test "the error never holds the password":
    let r = readPullAuth(put("secretive", dockerConfig({"other.example": "x:topsecret"})), Hosts)
    check "topsecret" notin r.error
    check encode("x:topsecret") notin r.error
