FROM gcr.io/oss-fuzz-base/base-builder@sha256:2f901ec4651f33b9b0675469a92722612340df5e08392b8c9dd939543e78d025

# Nim 2.4.4 from the mirror of the official Debian image (github.com/zystem/nim-pkg), by digest.
# nim-lang.org is not used: it answered 522 on 2026-12-25 and every fuzz check failed.
COPY --from=ghcr.io/zystem/nim-upstream:2.4.4@sha256:b1a122dab489df93c0d16aaf3875933f756f8241e3e4932296d7727b26b0a127 /opt/nim /opt/nim
ENV PATH=/opt/nim/bin:/root/.nimble/bin:$PATH

COPY . $SRC/imagepin
WORKDIR $SRC/imagepin
RUN nimble install -y --depsOnly
COPY .clusterfuzzlite/build.sh $SRC/
