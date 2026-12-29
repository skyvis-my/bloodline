#!/bin/sh
# Production entry point of the development watcher, in a disposable starter.
set -eu
cd "$(dirname "$0")/.."
cli=$PWD/bloodline-cli
work=$(mktemp -d)
cleanup() {
    if [ -n "${pid:-}" ]; then kill "$pid" 2>/dev/null || :; wait "$pid" || :; fi
    rm -rf "$work"
}
trap cleanup EXIT
if curl -qs --noproxy '*' --max-time 1 http://127.0.0.1:18486/health >/dev/null; then echo 'port 18486 busy' >&2; exit 1; fi
"$cli" new "$work/api-workspace"
cd "$work/api-workspace"
"$cli" dev >"$work/log" 2>&1 &
pid=$!
wait_line() {
    n=0
    until grep -q "$1" "$work/log"; do
        n=$((n+1))
        if [ "$n" -gt 900 ] || ! kill -0 "$pid" 2>/dev/null; then cat "$work/log"; exit 1; fi
        sleep .1
    done
}
wait_line 'HTTP /health returned 200'
wait_line '→ pass'
cp api/projects.blood "$work/good"
printf '\ninvalid blood\n' >>api/projects.blood
wait_line 'build failed'
test "$(curl -qfs --noproxy '*' --max-time 2 http://127.0.0.1:18486/health)" = ready
cp "$work/good" api/projects.blood
wait_line 'Reload #3 launched'
kill "$pid"
wait "$pid" || :
pid=
n=0
while curl -qs --noproxy '*' --max-time 1 http://127.0.0.1:18486/health >/dev/null; do
    n=$((n+1))
    if [ "$n" -gt 80 ]; then echo "worker survived shutdown" >&2; exit 1; fi
    sleep .1
done
echo 'Default development server, diagnostics, failed build retention and recovery passed'
