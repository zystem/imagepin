FROM gcr.io/oss-fuzz-base/base-builder@sha256:08dbf6ba37fc7079a554546bf74df8a07e4ebf51365a565ec52e4f237f64b07d

# Nim 2.4.4 from the image ghcr.io/zystem/nim-upstream (the mirror of the official Debian image, glibc like this base), by digest.
# nim-lang.org is not used: it answered 522 on 2026-12-25 and every fuzz check failed.
COPY --from=ghcr.io/zystem/nim-upstream:2.4.4@sha256:b1a122dab489df93c0d16aaf3875933f756f8241e3e4932296d7727b26b0a127 /opt/nim /opt/nim
ENV PATH=/opt/nim/bin:/root/.nimble/bin:$PATH

COPY . $SRC/imagepin
WORKDIR $SRC/imagepin
RUN nimble install -y --depsOnly
COPY .clusterfuzzlite/build.sh $SRC/
