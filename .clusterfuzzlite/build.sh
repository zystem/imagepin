#!/bin/sh
# ClusterFuzzLite wants a build.sh; the work is in tools/fuzz.py (clang, libFuzzer).
set -eu
exec python3 -I "$SRC/imagepin/tools/fuzz.py" build --out "$OUT"
