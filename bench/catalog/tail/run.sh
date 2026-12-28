#!/bin/sh
# Run one concurrent wrk group per endpoint. No combined percentile averaging.
set -eu
base=${1:?usage: run.sh http://127.0.0.1:PORT [output-directory]}
base=${base%/}
out=${2:-bin/tail-$(date +%Y%m%d-%H%M%S)}
dir=$(cd "$(dirname "$0")" && pwd)
seconds=${SECONDS_PER_ROUTE:-5}
connections=${CONNECTIONS_PER_ROUTE:-4}
case "$seconds:$connections" in *[!0-9:]*|:*|*:) exit 2;; esac
[ "$seconds" -gt 0 ] && [ "$seconds" -le 60 ] && [ "$connections" -gt 0 ] && [ "$connections" -le 256 ] || exit 2
command -v wrk >/dev/null
mkdir -p "$(dirname "$out")"
mkdir "$out"
cat >"$out/routes" <<'ROUTES'
ready GET /health/ready 200
item GET /items/42 200
list GET /items?limit=1&offset=0 200
create POST /items 201
missing GET /items/43 404
invalid GET /items/0 422
ROUTES
pids=""
trap 'for pid in $pids; do kill "$pid" 2>/dev/null || :; done' EXIT
trap 'exit 1' INT TERM
while read -r label method path expected; do
    LABEL=$label METHOD=$method EXPECTED=$expected RESULT="$out/$label.csv" \
        wrk -t1 -c"$connections" -d"${seconds}s" -T2s -s "$dir/latency.lua" "$base$path" >"$out/$label.log" 2>&1 &
    pids="$pids $!"
done <"$out/routes"
failed=0
for pid in $pids; do wait "$pid" || failed=1; done
pids=""
echo 'route,requests,rps,p50_us,p99_us,p999_us,unexpected_status,transport_errors' >"$out/results.csv"
while read -r label method path expected; do
    result=$out/$label.csv
    if ! test -s "$result"; then cat "$out/$label.log" >&2; failed=1; continue; fi
    cat "$result" >>"$out/results.csv"
    awk -F, 'NF!=8 || $2<=0 || $7!=0 || $8!=0 {exit 1}' "$result" || failed=1
done <"$out/routes"
cat "$out/results.csv"
exit "$failed"
