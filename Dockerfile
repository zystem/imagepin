FROM ghcr.io/zystem/nim:2.4.4-alpine@sha256:684b8d15fa41f6ddc6430756040c11aea6c7fb173f3eb580d28179b6e7d47a4f AS builder

WORKDIR /src

RUN apk add --no-cache \
    gcc \
    musl-dev \
    openssl-dev \
    git

COPY imagepin.nimble .
RUN nimble install -y --depsOnly

COPY src src
RUN mkdir -p /out \
    && nimble buildPinner \
    && cp build/imagepin /out/imagepin

FROM alpine:3.25@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e

RUN apk add --no-cache ca-certificates

RUN mkdir -p /data && chown 65534:65534 /data

COPY --from=builder /out/imagepin /usr/local/bin/imagepin
COPY LICENSE THIRD_PARTY_NOTICES /usr/share/licenses/imagepin/

USER 65534:65534

EXPOSE 9090

ENTRYPOINT ["/usr/local/bin/imagepin"]
