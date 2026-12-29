FROM --platform=linux/amd64 golang:1.24-bookworm AS relay-build

ARG TPROXY_COMMIT=c8adb8b7c6b7fc46c12ae3acb68be9070c26a8e8
ARG TPROXY_ARCHIVE_SHA256=a78b48f536180143dd7005785ca397310c36ee0b132e19949a45d64f586ab549

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
RUN curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
        "https://github.com/telegramdesktop/tproxy-server/archive/${TPROXY_COMMIT}.tar.gz" \
        --output /tmp/tproxy-server.tar.gz \
    && echo "${TPROXY_ARCHIVE_SHA256}  /tmp/tproxy-server.tar.gz" | sha256sum --check \
    && tar -xzf /tmp/tproxy-server.tar.gz --strip-components=1 -C /src \
    && rm /tmp/tproxy-server.tar.gz

RUN go test ./... \
    && mkdir -p /out \
    && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 \
       go build -trimpath -ldflags="-s -w" -o /out/tproxy-server ./cmd/tproxy-server

FROM --platform=linux/amd64 debian:bookworm-slim AS mtproxy-build

ARG MTPROXY_COMMIT=f36d8af769ffaeac36978d38c2c0f6d1104c2137
ARG MTPROXY_ARCHIVE_SHA256=919795c416b870670841a21d1930ad97a24c7b84b9eb8c6f9e3de32f2fdf4655

RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential ca-certificates curl libssl-dev zlib1g-dev \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src/mtproxy
RUN curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
        "https://github.com/TelegramMessenger/MTProxy/archive/${MTPROXY_COMMIT}.tar.gz" \
        --output /tmp/mtproxy.tar.gz \
    && echo "${MTPROXY_ARCHIVE_SHA256}  /tmp/mtproxy.tar.gz" | sha256sum --check \
    && tar -xzf /tmp/mtproxy.tar.gz --strip-components=1 -C /src/mtproxy \
    && rm /tmp/mtproxy.tar.gz \
    && make -j"$(nproc)" \
    && test -x objs/bin/mtproto-proxy

FROM --platform=linux/amd64 debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates iproute2 libssl3 socat zlib1g \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 10001 tproxy \
    && useradd --uid 10001 --gid tproxy --no-create-home --shell /usr/sbin/nologin tproxy \
    && groupadd --gid 10002 mtproxy \
    && useradd --uid 10002 --gid mtproxy --no-create-home --shell /usr/sbin/nologin mtproxy

COPY --from=relay-build /out/tproxy-server /usr/local/bin/tproxy-server
COPY --from=mtproxy-build /src/mtproxy/objs/bin/mtproto-proxy /usr/local/bin/mtproto-proxy
COPY docker/run-mtproxy.sh /usr/local/bin/run-mtproxy
COPY docker/run-tproxy.sh /usr/local/bin/run-tproxy
RUN chmod 0755 /usr/local/bin/tproxy-server /usr/local/bin/mtproto-proxy \
    /usr/local/bin/run-mtproxy /usr/local/bin/run-tproxy

ENTRYPOINT []
