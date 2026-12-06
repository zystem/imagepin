FROM nimlang/nim:2.2.4-alpine AS builder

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

FROM alpine:3.24

RUN apk add --no-cache ca-certificates

RUN mkdir -p /data && chown 65534:65534 /data

COPY --from=builder /out/imagepin /usr/local/bin/imagepin
COPY LICENSE THIRD_PARTY_NOTICES /usr/share/licenses/imagepin/

USER 65534:65534

EXPOSE 9090

ENTRYPOINT ["/usr/local/bin/imagepin"]
