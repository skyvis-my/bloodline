#!/bin/sh
# A rejected edit must leave the prior handler active and the next save usable.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
tmp=$(mktemp -d)
trap 'if [ -n "${watcher:-}" ]; then kill "$watcher" 2>/dev/null || :; wait "$watcher" || :; fi; rm -rf "$tmp"' EXIT
if lsof -nP -iTCP:18487 -sTCP:LISTEN >/dev/null; then echo "port 18487 busy" >&2; exit 1; fi
mode=${1:---resident}
case "$mode" in
  --logic|--auto) live=logic/read/live.blood ;;
  --resident) live=api/live.blood ;;
  *) exit 2 ;;
esac
template=$mode
if [ "$mode" = --auto ]; then template=--logic; fi
sh bench/dx/features/resident/new.sh "$tmp/app" "$template"
cd "$tmp/app"
set -- dev --reload "$mode"
if [ "$mode" = --auto ]; then set -- dev; fi
"$root/bloodline-cli" "$@" >"$tmp/watch.log" 2>&1 &
watcher=$!
read_order() {
    curl -qfs --noproxy '*' --max-time 2 -H 'X-Demo-Role: member' http://127.0.0.1:18487/orders/42
}
until_ready() {
    i=0
    until "$@"; do
        i=$((i+1))
        if [ "$i" -gt 300 ] || ! kill -0 "$watcher" 2>/dev/null; then cat "$tmp/watch.log"; exit 1; fi
        sleep 0.1
    done
}
matches_order() { [ "$(read_order)" = "{\"id\":$1}" ]; }
until_ready matches_order 42
if [ "${BLOOD_DEV_ORC:-}" = 1 ]; then
    # A fresh process per save can mask a missing daemon environment key.
    (if [ "$template" = --logic ]; then cd logic; fi
     BLOOD_DEV_BACKEND=llvm BLOOD_DAEMON=1 blood daemon status)
    # Allow the adaptive pressure check to sample the loaded LLVM library.
    sleep 0.5
    matches_order 42
fi
cp "$live" "$tmp/good"
printf '\nthis is invalid Blood\n' >>"$live"
until_ready grep -q 'retaining the previous generation' "$tmp/watch.log"
matches_order 42
sed 's/id: 42/id: 6 * 8/' "$tmp/good" >"$live"
until_ready matches_order 48
if [ "$mode" = --auto ]; then
    printf 'namespace read\npub fn edited() -> u64 { 51 }\n' >logic/read/helper.blood
    sed 's/id: 42/id: edited()/' "$tmp/good" >"$live"
    until_ready matches_order 51
    sed 's/51/52/' logic/read/helper.blood >"$tmp/helper"
    mv "$tmp/helper" logic/read/helper.blood
    until_ready matches_order 52
fi
printf '\n// host changed\n' >>api/main.blood
until_ready grep -q 'restart required' "$tmp/watch.log"
if wait "$watcher"; then exit 1; fi
watcher=
if lsof -nP -iTCP:18487 -sTCP:LISTEN >/dev/null; then exit 1; fi
echo "Resident recovery and host invalidation passed"
