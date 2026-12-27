FROM gcr.io/oss-fuzz-base/base-builder@sha256:3559aac7afdd97af6a2084276b32c537d47c39e0afafb55e9daeef58c8004020

# Nim 2.4.2 from the mirror of the official Debian image (github.com/zystem/nim-pkg), by digest.
# nim-lang.org is not used: it answered 522 on 2026-12-25 and every fuzz check failed.
COPY --from=ghcr.io/zystem/nim-upstream:2.4.2@sha256:1ea3d38e4ac7d2ec0ea304c0f8ca923cdcbe3d94953dc93ccac5e3541e28ec73 /opt/nim /opt/nim
ENV PATH=/opt/nim/bin:/root/.nimble/bin:$PATH

COPY . $SRC/imagepin
WORKDIR $SRC/imagepin
RUN nimble install -y --depsOnly
COPY .clusterfuzzlite/build.sh $SRC/
