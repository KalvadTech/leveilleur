FROM erlang:29-alpine@sha256:3dafa493351d5cb1dba578c0b49219902a665c56e0b4a86ea6b08779902b1a5d AS builder

RUN apk add --no-cache \
    bash=5.3.9-r1 \
    build-base=0.5-r4 \
    git=2.54.1-r0

WORKDIR /app
COPY rebar.config rebar.lock ./
RUN rebar3 get-deps

COPY src src
COPY include include
COPY priv priv
COPY cli cli
COPY rel rel
RUN rebar3 as prod release

FROM alpine:3.24.4

RUN apk add --no-cache \
    ca-certificates=20261020-r0 \
    libstdc++=15.2.0-r5 \
    liblksctp=1.0.19-r5 \
    ncurses-libs=6.6_p20260516-r0 \
    openssl=3.5.10-r0 \
    tzdata=2026f-r0 \
    && addgroup -S leveilleur \
    && adduser -S -G leveilleur -h /opt/leveilleur leveilleur \
    && mkdir -p /data \
    && chown -R leveilleur:leveilleur /data

COPY --from=builder --chown=leveilleur:leveilleur /app/_build/prod/rel/leveilleur /opt/leveilleur

ENV PORT=8080 \
    DATA_DIR=/data \
    HOME=/opt/leveilleur

USER leveilleur
WORKDIR /opt/leveilleur
EXPOSE 8080
VOLUME ["/data"]

HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1

ENTRYPOINT ["/opt/leveilleur/bin/leveilleur"]
CMD ["foreground"]
