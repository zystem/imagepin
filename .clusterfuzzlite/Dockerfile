FROM gcr.io/oss-fuzz-base/base-builder@sha256:5c9ca0aedf9137c79c36219a47904393c3a0dcfd9ac3ae0d6cefd47a69ce482b

# Nim 2.4.2 for glibc, checked against the SHA-256 that nim-lang.org publishes
# (nim-2.4.2-linux_x64.tar.xz.sha256).
ARG NIM_SHA256=0ee5b16e81852a956d4fddb4aa44b5958c645c992132fa43be45f489573ee325
RUN curl -sSfL -o /tmp/nim.tar.xz https://nim-lang.org/download/nim-2.4.2-linux_x64.tar.xz \
    && echo "$NIM_SHA256  /tmp/nim.tar.xz" | sha256sum -c - \
    && tar -C /opt -xJf /tmp/nim.tar.xz \
    && rm /tmp/nim.tar.xz
ENV PATH=/opt/nim-2.4.2/bin:/root/.nimble/bin:$PATH

COPY . $SRC/imagepin
WORKDIR $SRC/imagepin
RUN nimble install -y --depsOnly
COPY .clusterfuzzlite/build.sh $SRC/
