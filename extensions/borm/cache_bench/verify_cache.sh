#!/bin/sh
set -eu
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
pid=
trap 'if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi; rm -rf "$tmp"' EXIT
./bloodline-cli new "$tmp/app" --with borm --with-cache --db postgres
port=$(blood run tests/runtime/free_port.blood)
redis-server --bind 127.0.0.1 --port "$port" --save '' --appendonly no --dir "$tmp" >"$tmp/log" 2>&1 &
pid=$!
sed "s/PORT/$port/" extensions/borm/starter/projects/project_cache_test.in >"$tmp/app/hp/project_cache_tests.blood"
cd "$tmp/app"
blood pkg fetch
grep -q 'Ready to accept connections' "$tmp/log" || { cat "$tmp/log"; exit 1; }
blood test hp
blood check
blood lint
blood build hp.main --release -o "$tmp/server"
