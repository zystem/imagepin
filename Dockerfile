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

FROM alpine:3.24@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf

RUN apk add --no-cache ca-certificates

RUN mkdir -p /data && chown 65534:65534 /data

COPY --from=builder /out/imagepin /usr/local/bin/imagepin
COPY LICENSE THIRD_PARTY_NOTICES /usr/share/licenses/imagepin/

USER 65534:65534

EXPOSE 9090

ENTRYPOINT ["/usr/local/bin/imagepin"]
