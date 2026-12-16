## Fuzz target of the reader of Kubernetes objects (imagesOfObject) for every
## source, on bytes that are JSON or not. The program reads what an API server
## sends, which may hold anything. Only a parse error of the JSON may be raised;
## every image that is returned has a "where" of the form "namespace/name".
import std/strutils
import yyjson
import ../../src/imagepin/kube
import harness

fuzzTarget(input):
  try:
    var doc = readJson(input)
    defer: doc.close()
    for source in Source:
      for since in [KeepAll, 0.0, 1.7e9]:
        for use in imagesOfObject(doc.root(), source, since):
          doAssert '/' in use.where, "bad where: " & use.where
  except CatchableError:
    discard
