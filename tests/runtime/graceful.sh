#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
server="$tmp/managed"
stop() {
    if command -v pkill >/dev/null 2>&1; then pkill -f "$server" >/dev/null 2>&1 || :; fi
    rm -rf "$tmp"
}
trap stop EXIT HUP INT TERM
blood pkg fetch
blood build sample.managed.main --dev -o "$server"
blood run tests/runtime/graceful.blood -- "$server"
