#!/bin/sh
set -eu

: "${MTPROXY_SECRET:?MTPROXY_SECRET is required}"
: "${MTPROXY_PUBLIC_IP:?MTPROXY_PUBLIC_IP is required}"

test -r /run/mtproxy/proxy-secret
test -r /run/mtproxy/proxy-multi.conf

local_ip="$(ip -4 route get 149.154.175.50 | awk '{for (i = 1; i <= NF; i++) if ($i == "src") {print $(i + 1); exit}}')"
if [ -z "$local_ip" ]; then
    echo "Could not determine MTProxy container IPv4 address for --nat-info" >&2
    exit 1
fi

exec /usr/local/bin/mtproto-proxy \
    -p 8888 \
    -H 2398 \
    -S "$MTPROXY_SECRET" \
    --nat-info "$local_ip:$MTPROXY_PUBLIC_IP" \
    --aes-pwd /run/mtproxy/proxy-secret /run/mtproxy/proxy-multi.conf \
    -M 1 \
    -C 4096
