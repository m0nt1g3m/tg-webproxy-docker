#!/bin/sh
set -eu

: "${MTPROXY_SECRET:?MTPROXY_SECRET is required}"
: "${MTPROXY_PUBLIC_IP:?MTPROXY_PUBLIC_IP is required}"

is_ipv4() {
    printf '%s\n' "$1" | awk -F. '
        NF != 4 { exit 1 }
        {
            for (i = 1; i <= 4; i++) {
                if ($i !~ /^[0-9]+$/ || $i + 0 > 255) exit 1
            }
        }
    '
}

is_public_ipv4() {
    printf '%s\n' "$1" | awk -F. '
        NF != 4 { exit 1 }
        {
            for (i = 1; i <= 4; i++) {
                if ($i !~ /^[0-9]+$/ || $i + 0 > 255) exit 1
                octet[i] = $i + 0
            }
            a = octet[1]
            b = octet[2]
            c = octet[3]
            if (a == 0 || a == 10 || a == 127 || a >= 224 ||
                (a == 100 && b >= 64 && b <= 127) ||
                (a == 169 && b == 254) ||
                (a == 172 && b >= 16 && b <= 31) ||
                (a == 192 && b == 168) ||
                (a == 192 && b == 0 && (c == 0 || c == 2)) ||
                (a == 198 && (b == 18 || b == 19)) ||
                (a == 198 && b == 51 && c == 100) ||
                (a == 203 && b == 0 && c == 113)) exit 1
        }
    '
}

if ! is_public_ipv4 "$MTPROXY_PUBLIC_IP"; then
    echo "MTPROXY_PUBLIC_IP must be a nonzero, unicast public IPv4 address" >&2
    exit 1
fi

test -r /run/mtproxy/proxy-secret
test -r /run/mtproxy/proxy-multi.conf

local_ip="$(ip -4 route get 149.154.175.50 | awk '{for (i = 1; i <= NF; i++) if ($i == "src") {print $(i + 1); exit}}')"
if ! is_ipv4 "$local_ip" || [ "$local_ip" = "0.0.0.0" ]; then
    echo "Could not determine MTProxy container IPv4 address for --nat-info" >&2
    exit 1
fi

echo "MTProxy NAT mapping: ${local_ip} -> ${MTPROXY_PUBLIC_IP}"

exec /usr/local/bin/mtproto-proxy \
    -p 8888 \
    -H 2398 \
    -S "$MTPROXY_SECRET" \
    --nat-info "$local_ip:$MTPROXY_PUBLIC_IP" \
    --aes-pwd /run/mtproxy/proxy-secret /run/mtproxy/proxy-multi.conf \
    -M 1 \
    -C 4096
