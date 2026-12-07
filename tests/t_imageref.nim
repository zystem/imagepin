import std/strutils
import unittest2
import ../src/imagepin/imageref

proc digestOf64(): string =
  "sha256:" & "0123456789abcdef".repeat(4)

suite "image references":
  test "registry, project, repository, tag":
    let r = parseImageRef("harbor.test/team/app/web:1.2.3")
    check r.registry == "harbor.test"
    check r.path == "team/app/web"
    check r.project == "team"
    check r.repository == "app/web"
    check r.tag == "1.2.3"
    check r.digest == ""

  test "registry with a port":
    let r = parseImageRef("harbor.test:5000/team/app:v1")
    check r.registry == "harbor.test:5000"
    check r.tag == "v1"

  test "a port is not a tag":
    let r = parseImageRef("harbor.test:5000/team/app")
    check r.registry == "harbor.test:5000"
    check r.tag == ""
    check r.path == "team/app"

  test "digest, with and without a tag":
    let d = digestOf64()
    let a = parseImageRef("harbor.test/team/app@" & d)
    check a.digest == d
    check a.tag == ""
    let b = parseImageRef("harbor.test/team/app:v1@" & d)
    check b.digest == d
    check b.tag == "v1"
    check b.path == "team/app"

  test "docker hub names have no harbor project":
    let r = parseImageRef("nginx:1.27")
    check r.registry == "docker.io"
    check r.project == ""
    let s = parseImageRef("library/nginx")
    check s.registry == "docker.io"
    check s.project == "library"

  test "localhost is a registry":
    check parseImageRef("localhost/a/b:1").registry == "localhost"

  test "bad references raise":
    expect ValueError: discard parseImageRef("")
    expect ValueError: discard parseImageRef("a b")
    expect ValueError: discard parseImageRef("harbor.test/a/b@sha256:xyz")
    expect ValueError: discard parseImageRef("harbor.test/a/b:")

  test "digest from the imageID of a container status":
    let d = digestOf64()
    check digestFromImageId("harbor.test/a/b@" & d) == d
    check digestFromImageId("docker-pullable://harbor.test/a/b@" & d) == d
    check digestFromImageId("sha256:" & d[7 .. ^1]) == ""
    check digestFromImageId("") == ""

  test "the tag of a cluster is one name, the same in every repository":
    check pinTagName("prod-1") == "imagepin-prod-1"
    check pinTagName("a.b") == "imagepin-a.b"
    check pinTagName("prod") != pinTagName("prod-1")
    expect ValueError: discard pinTagName("Prod")
    expect ValueError: discard pinTagName("")
    check pinTagName("x".repeat(40)).len <= 128          # Harbor's limit for a tag

  test "a tag name that Harbor accepts":
    check isValidTagName("imagepin-prod-1")
    check isValidTagName("keep_Prod.1")
    check isValidTagName("a")
    check isValidTagName("x".repeat(128))
    check not isValidTagName("")
    check not isValidTagName("x".repeat(129))
    check not isValidTagName("-a")
    check not isValidTagName(".a")
    check not isValidTagName("a b")
    check not isValidTagName("a:b")
    check not isValidTagName("a/b")

  test "cluster names":
    check isValidClusterName("prod-1")
    check isValidClusterName("a.b")
    check not isValidClusterName("")
    check not isValidClusterName("Prod")
    check not isValidClusterName("-a")
    check not isValidClusterName("a_b")
    check not isValidClusterName("a/b")
    check not isValidClusterName("x".repeat(41))
    check isValidClusterName("x".repeat(40))
