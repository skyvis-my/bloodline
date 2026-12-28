#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
pid=
trap 'if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi; rm -rf "$tmp"' EXIT
./bloodline-cli new "$tmp/app" --profile high-pressure --db postgres
port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
redis-server --bind 127.0.0.1 --port "$port" --save '' --appendonly no --dir "$tmp" >"$tmp/log" 2>&1 &
pid=$!
sed "s/PORT/$port/" high_pressure/starter/project_cache_test.in >"$tmp/app/hp/project_cache_tests.blood"
cd "$tmp/app"
blood pkg fetch
grep -q 'Ready to accept connections' "$tmp/log" || { cat "$tmp/log"; exit 1; }
blood test hp
blood check
blood lint
blood build hp.main --release -o "$tmp/server"
