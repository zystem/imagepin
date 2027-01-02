FROM gcr.io/oss-fuzz-base/base-builder@sha256:a8afac76d8d4c0a9df880108400a35421ba02a94fe6fe8bd6a11ce17bad5600f

# Nim 2.4.4 from the image ghcr.io/zystem/nim-upstream (the mirror of the official Debian image, glibc like this base), by digest.
# nim-lang.org is not used: it answered 522 on 2026-12-25 and every fuzz check failed.
COPY --from=ghcr.io/zystem/nim-upstream:2.4.4@sha256:b1a122dab489df93c0d16aaf3875933f756f8241e3e4932296d7727b26b0a127 /opt/nim /opt/nim
ENV PATH=/opt/nim/bin:/root/.nimble/bin:$PATH

COPY . $SRC/imagepin
WORKDIR $SRC/imagepin
RUN nimble install -y --depsOnly
COPY .clusterfuzzlite/build.sh $SRC/
