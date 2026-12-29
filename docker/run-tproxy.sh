#!/bin/sh
set -eu

exec /usr/local/bin/tproxy-server -config /etc/tproxy-server/config.json
