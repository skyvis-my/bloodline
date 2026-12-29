#!/bin/sh
# One synthetic application at a time. All validation is in contracts.blood.
set -eu
out=${1:?usage: run.sh NEW_OUTPUT [--bloodline-only]}
mkdir "$out"
out=$(cd "$out" && pwd -P)
cd "$(dirname "$0")/../../.."
export BLOODLINE_ROOT="$PWD"
here="$PWD/bench/dx/features"
tmp=$(mktemp -d)
pid=
stop() {
    if [ -n "$pid" ]; then
        kill "$pid" 2>/dev/null || :
        wait "$pid" 2>/dev/null || :
        pid=
    fi
}
trap 'stop; rm -rf "$tmp"' EXIT
trap 'exit 1' INT TERM
apps=bloodline
case ${2:-} in
    --bloodline-only) ;;
    --adonis) apps="bloodline adonis" ;;
    ""|--contracts) apps="bloodline elysia express fastify hono koa polka tinyhttp itty h3 hapi" ;;
    *) echo 'Expected --bloodline-only, --adonis or --contracts' >&2; exit 2 ;;
esac
{
    date -u
    uname -sm
    blood --version
    curl --version | head -1
    if [ "$apps" != bloodline ]; then node --version; fi
    case "$apps" in *elysia*) bun --version ;; esac
} >"$out/environment.txt"
blood run skills/bloodline/scripts/new.blood -- "$tmp/workspace"
(
    cd "$tmp/workspace"
    for file in api/*.blood; do
        case "$file" in api/package.blood|api/main.blood) ;; *) rm "$file";; esac
    done
    cp "$here/bloodline.blood" api/main.blood
    blood pkg fetch
    blood build api.main -o "$tmp/server"
)
url=http://127.0.0.1:18487
for app in $apps; do
    if curl -qs --noproxy '*' --max-time 1 "$url/health" >/dev/null; then echo 'Port 18487 busy' >&2; exit 1; fi
    case "$app" in
        bloodline) set -- "$tmp/server" ;;
        adonis) set -- node "$here/../adonis/orders.mjs" ;;
        elysia) set -- bun "$here/$app.mjs" ;;
        express|fastify|hono|koa) set -- node "$here/$app.mjs" ;;
        *) set -- node "$here/peers.mjs" "$app" ;;
    esac
    "$@" >"$out/$app.log" 2>&1 &
    pid=$!
    tries=0
    until [ "$(curl -qfs --noproxy '*' --max-time 1 "$url/health")" = ready ]; do
        tries=$((tries+1))
        if ! kill -0 "$pid" 2>/dev/null || [ "$tries" -gt 300 ]; then cat "$out/$app.log" >&2; exit 1; fi
        sleep 0.05
    done
    kill -0 "$pid"
    blood run "$here/contracts.blood" -- "$app" "$here/baseline.jsonl" >>"$out/baseline.jsonl"
    blood run "$here/contracts.blood" -- "$app" "$here/scenarios.jsonl" >>"$out/contracts.jsonl"
    if [ "$app" = bloodline ]; then
        curl -qfsS --noproxy '*' "$url/openapi.json" >"$out/openapi.json"
        blood run "$here/contracts.blood" -- --schema "$out/openapi.json"
        blood run tools/contract_cases.blood -- "$out/openapi.json" --format json >"$out/vectors.json"
        blood run "$here/contracts.blood" -- --generated "$out/vectors.json" >"$out/generated.jsonl"
    fi
    stop
    echo "$app passed"
done
mode=--report
if [ "$apps" = bloodline ]; then mode=--local; fi
if [ "$apps" = "bloodline adonis" ]; then mode=--adonis; fi
blood run "$here/contracts.blood" -- "$mode" "$out" >"$out/report.md"
cat "$out/report.md"
