FROM gcr.io/oss-fuzz-base/base-builder@sha256:a8afac76d8d4c0a9df880108400a35421ba02a94fe6fe8bd6a11ce17bad5600f

# Nim 2.4.4 comes only from zystem/nim-pkg: the deb of its release nim-2.4.4-r4, checked against its SHA256SUMS.
# (`gh attestation verify nim_2.4.4-4_amd64.deb --repo zystem/nim-pkg` passed on 2026-12-31.) nim-lang.org is not used.
ADD --checksum=sha256:543f256dcb1502a078031e18a52e2df6c77d005a417a671a67d890e37de46176 \
  https://github.com/zystem/nim-pkg/releases/download/nim-2.4.4-r4/nim_2.4.4-4_amd64.deb /tmp/nim.deb
RUN apt-get update && apt-get install -y --no-install-recommends /tmp/nim.deb && rm -rf /tmp/nim.deb /var/lib/apt/lists/*
ENV PATH=/root/.nimble/bin:$PATH

COPY . $SRC/imagepin
WORKDIR $SRC/imagepin
RUN nimble install -y --depsOnly
COPY .clusterfuzzlite/build.sh $SRC/
