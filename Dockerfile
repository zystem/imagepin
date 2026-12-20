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

FROM alpine:3.24@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf

RUN apk add --no-cache ca-certificates

RUN mkdir -p /data && chown 65534:65534 /data

COPY --from=builder /out/imagepin /usr/local/bin/imagepin
COPY LICENSE THIRD_PARTY_NOTICES /usr/share/licenses/imagepin/

USER 65534:65534

EXPOSE 9090

ENTRYPOINT ["/usr/local/bin/imagepin"]
