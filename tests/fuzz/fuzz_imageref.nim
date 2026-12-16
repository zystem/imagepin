## Fuzz target of the image reference parser, the same entry point as the
## program (parseImageRef). Invariant: a reference that parses renders back
## (registry/path[:tag][@digest]) and parses again to the same value; the only
## error that may be raised is ValueError.
import ../../src/imagepin/imageref
import harness

proc render(r: ImageRef): string =
  result = r.registry & "/" & r.path
  if r.tag.len > 0: result.add ":" & r.tag
  if r.digest.len > 0: result.add "@" & r.digest

fuzzTarget(input):
  try:
    let a = parseImageRef(input)
    doAssert parseImageRef(render(a)) == a, "render and parse again changed: " & render(a)
    discard (a.project, a.repository)
    discard digestFromImageId(input)
  except ValueError:
    discard
