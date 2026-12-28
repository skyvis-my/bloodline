#!/bin/sh
# Prove that SIGTERM on the managed sample drains the traffic it already admitted within its grace
# period and refuses new work. Run from the repository root.
#
# sample.managed owns loopback port 18643, so the port is never chosen here. tests/graceful.blood
# waits until 18643 is free before it starts a listener, which keeps this run clear of the other
# managed-suite runs, and it stops its own process on every exit path.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
server="$tmp/managed"
stop() {
    if command -v pkill >/dev/null 2>&1; then pkill -f "$server" >/dev/null 2>&1 || :; fi
    rm -rf "$tmp"
}
trap stop EXIT HUP INT TERM
blood pkg fetch
blood build sample.managed.main --dev -o "$server"
blood run tests/graceful.blood -- "$server"
