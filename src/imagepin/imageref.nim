## Parsing of container image references and the name of the Harbor tag
## that pins an image.

import std/[strutils, sequtils]

type
  ImageRef* = object
    registry*: string   ## host[:port]; "docker.io" when the reference has none
    path*: string       ## everything after the registry, "project/sub/repo"
    tag*: string        ## empty when the reference has none
    digest*: string     ## "sha256:<64 hex>" or empty

const
  PinTagPrefix* = "imagepin-"
  DigestHexLen = 64

proc isHex(s: string): bool =
  s.len > 0 and s.allIt(it in {'0'..'9', 'a'..'f'})

proc isValidDigest*(d: string): bool =
  d.len == len("sha256:") + DigestHexLen and d.startsWith("sha256:") and
    isHex(d[7 .. ^1])

proc digestFromImageId*(imageId: string): string =
  ## The digest in the `imageID` of a container status, or "". The forms are
  ## `docker-pullable://host/p/r@sha256:...`, `host/p/r@sha256:...` and a bare
  ## `sha256:...` (a local image id, not a manifest digest: it is no use).
  let at = imageId.rfind("@sha256:")
  if at < 0:
    return ""
  let d = imageId[at + 1 .. ^1]
  if isValidDigest(d): d else: ""

proc parseImageRef*(s: string): ImageRef =
  ## Raises ValueError for text that is not a reference.
  var rest = s.strip()
  if rest.len == 0 or ' ' in rest:
    raise newException(ValueError, "bad image reference: '" & s & "'")
  let at = rest.find('@')
  if at >= 0:
    result.digest = rest[at + 1 .. ^1]
    rest = rest[0 ..< at]
    if not isValidDigest(result.digest):
      raise newException(ValueError, "unsupported digest in '" & s & "'")
  let lastSlash = rest.rfind('/')
  let colon = rest.rfind(':')
  if colon > lastSlash:
    result.tag = rest[colon + 1 .. ^1]
    rest = rest[0 ..< colon]
    if result.tag.len == 0:
      raise newException(ValueError, "empty tag in '" & s & "'")
  let slash = rest.find('/')
  let first = if slash < 0: rest else: rest[0 ..< slash]
  if slash >= 0 and ('.' in first or ':' in first or first == "localhost"):
    result.registry = first
    result.path = rest[slash + 1 .. ^1]
  else:
    result.registry = "docker.io"
    result.path = rest
  if result.path.len == 0:
    raise newException(ValueError, "no repository in '" & s & "'")

proc project*(r: ImageRef): string =
  ## The Harbor project: the first path component, "" when there is only one.
  let slash = r.path.find('/')
  if slash < 0: "" else: r.path[0 ..< slash]

proc repository*(r: ImageRef): string =
  ## The Harbor repository name inside the project.
  let slash = r.path.find('/')
  if slash < 0: "" else: r.path[slash + 1 .. ^1]

proc isValidClusterName*(name: string): bool =
  ## Lower case letters, digits, '.' and '-'; starts with a letter or digit.
  ## 40 characters at most, so the whole tag stays under Harbor's 128.
  if name.len == 0 or name.len > 40 or name[0] notin {'a'..'z', '0'..'9'}:
    return false
  name.allIt(it in {'a'..'z', '0'..'9', '.', '-'})

proc isValidTagName*(tag: string): bool =
  ## What Harbor (the OCI distribution spec) accepts as a tag: 1 to 128
  ## characters, letters, digits, '_', '.', '-'; the first is not '.' or '-'.
  if tag.len == 0 or tag.len > 128 or tag[0] in {'.', '-'}:
    return false
  tag.allIt(it in {'a'..'z', 'A'..'Z', '0'..'9', '_', '.', '-'})

proc pinTagName*(cluster: string): string =
  ## The tag of one cluster: the same name in every repository, on the one image
  ## of that repository that the cluster pins. Another cluster, with another
  ## imagepin, has another tag name, so the two do not touch each other's tags.
  if not isValidClusterName(cluster):
    raise newException(ValueError, "not a valid cluster name: '" & cluster & "'")
  PinTagPrefix & cluster
