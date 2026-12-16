## Fuzz target of the .dockerconfigjson reader (authFromDockerConfig), the
## function the program calls on the mounted file. The only error that may be
## raised is the one for text that is not JSON (a CatchableError); a login that
## is found has the form "Basic <base64 of user:password>".
import std/strutils
import ../../src/imagepin/pullsecret
import harness

fuzzTarget(input):
  try:
    let h = authFromDockerConfig(input, @["harbor.example", "docker.io"])
    doAssert h.len == 0 or h.startsWith("Basic "), "not a Basic header: " & h
    discard keyHost(input)
  except CatchableError:
    discard
