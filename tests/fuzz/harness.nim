## The libFuzzer entry points, shared by the targets. A target is
## `fuzzTarget(input): body`, where `input` is the bytes as a string.
## Built through C with clang (`tools/fuzz.py build`), not gcc.

proc NimMain() {.importc.}

template fuzzTarget*(input, body: untyped) =
  proc LLVMFuzzerInitialize(argc: ptr cint, argv: pointer): cint {.exportc.} =
    NimMain()
    0

  proc LLVMFuzzerTestOneInput(data: ptr UncheckedArray[byte], size: csize_t): cint {.exportc.} =
    var input {.inject.} = newString(int(size))
    if size > 0:
      copyMem(addr input[0], data, int(size))
    body
    0
