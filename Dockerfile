FROM erlang:29.2.1-alpine@sha256:4457b77a9439da412df215c6d7945cdac6bc6a1deedcaea5034e93895e2e282c AS builder

RUN apk add --no-cache \
    bash=5.3.9-r2 \
    build-base=0.5-r4 \
    git=2.56.1-r0

ADD --checksum=sha256:e4946e0906c5116dc2fabf80ea4831adab69137b43c8aa1aed719d2e91093122 \
    https://github.com/erlang/rebar3/releases/download/3.28.1/rebar3 /usr/local/bin/rebar3
RUN chmod 755 /usr/local/bin/rebar3

WORKDIR /app
COPY rebar.config rebar.lock ./
RUN rebar3 get-deps

COPY src src
COPY include include
COPY priv priv
COPY cli cli
COPY rel rel
RUN rebar3 as prod release

FROM alpine:3.25.1@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e

LABEL org.opencontainers.image.source="https://github.com/KalvadTech/leveilleur"

RUN apk add --no-cache \
    ca-certificates=20261020-r0 \
    libstdc++=15.2.0-r9 \
    liblksctp=1.0.19-r5 \
    ncurses-libs=6.6_p20261114-r0 \
    openssl=3.5.10-r0 \
    tzdata=2026f-r0 \
    && addgroup -S leveilleur \
    && adduser -S -G leveilleur -h /opt/leveilleur leveilleur \
    && mkdir -p /data \
    && chown -R leveilleur:leveilleur /data

COPY --from=builder --chown=leveilleur:leveilleur /app/_build/prod/rel/leveilleur /opt/leveilleur

ARG VERSION=dev

ENV PORT=8080 \
    DATA_DIR=/data \
    HOME=/opt/leveilleur \
    ERL_EPMD_ADDRESS=127.0.0.1 \
    VERSION=${VERSION}

USER leveilleur
WORKDIR /opt/leveilleur
EXPOSE 8080
VOLUME ["/data"]

HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1

ENTRYPOINT ["/opt/leveilleur/bin/leveilleur"]
CMD ["foreground"]
