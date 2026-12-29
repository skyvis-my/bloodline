#!/bin/sh
set -eu

pid=${1:-$(pgrep -f "server.mjs" | head -1)}
[ -n "$pid" ] || { echo "peer process not found; start it with: sh scripts/run.sh start" >&2; exit 1; }
command -v lsof >/dev/null 2>&1 || { echo "lsof is required" >&2; exit 2; }

rows=$(lsof -nP -iTCP -a -p "$pid" 2>/dev/null | awk 'NR > 1 { print $4, $9 }' || true)
[ -n "$rows" ] || { echo "pid $pid has no TCP sockets" >&2; exit 1; }

loopback='^(127\.0\.0\.1|\[::1\]|::1):'
off=$(printf '%s\n' "$rows" | awk '{ split($2, a, ":"); addr=$2; sub(/:[0-9]+$/, "", addr); if (addr !~ /^127\./ && addr != "[::1]" && addr != "::1" && addr != "*") print }')

echo "pid $pid TCP sockets:"
printf '%s\n' "$rows" | sed 's/^/  /'
if [ -n "$off" ]; then
    echo "non-loopback endpoints:" >&2
    printf '%s\n' "$off" | sed 's/^/  /' >&2
    exit 1
fi
echo "egress: loopback only"
