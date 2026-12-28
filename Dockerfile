FROM ghcr.io/zystem/nim:2.4.2-alpine@sha256:cf5ea1b07d979a70b8dc0aec4481981bd345ddbc9306c3092d703e2e565f93d4 AS builder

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
