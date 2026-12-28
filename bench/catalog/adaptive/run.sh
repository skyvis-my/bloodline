#!/bin/sh
# Run from the repository root. Build an isolated, pinned copy of the catalog.
set -eu
out=${1:?pass a new output directory}
layout=${2:-simultaneous}
case $layout in sequential|simultaneous) ;; *) echo "Expected sequential or simultaneous" >&2; exit 1;; esac
mkdir "$out"
out=$(cd "$out" && pwd)
tmp=$(mktemp -d)
pid=
cleanup() {
    if [ -n "$pid" ]; then kill -TERM "$pid" 2>/dev/null || true; wait "$pid" || true; fi
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
revision=$(git rev-parse '4fc0c3e^{commit}')
git archive "$revision" workspace.blood package.lock bloodline sample plain | tar -xf - -C "$tmp"
cd "$tmp"
sed 's/let budget = bloodline.ConnectionBudget {}/let budget = bloodline.ConnectionBudget { adaptive: (args.get_cloned(3) ?? "on") == "on" }/' sample/catalog.blood >patched
grep -q 'adaptive:' patched
mv patched sample/catalog.blood
blood pkg fetch
blood build sample.catalog.main --release -o catalog
{ echo "$revision"; blood -V; wrk -v 2>&1 | head -1; uname -smr; shasum -a 256 catalog; uptime; } >"$out/environment.txt"
header=workload,pair,order,adaptive,rps,p99,requests,rss_kib
if [ "$layout" = simultaneous ]; then header=$header,cpu_us_per_request; fi
echo "$header" >"$out/results.csv"
cpu_time() {
    ps -o time= -p "$pid" | awk -F: '{print 60*$(NF-1)+$NF}'
}
trial() {
    name=$1 mode=$2 position=$3
    port=$((22400 + pair * 4 + position + offset))
    url=http://127.0.0.1:$port/items/42
    ./catalog "$port" 32 512 "$mode" &
    pid=$!
    tries=0
    until curl -fsS "$url" 2>/dev/null | grep -Fxq '{"id":42,"name":"Ada"}'; do
        kill -0 "$pid"; tries=$((tries+1)); [ "$tries" -lt 100 ]; sleep 0.05
    done
    set -- -t2 -c32 --latency
    if [ "$name" = close ]; then set -- -t2 -c8 --latency -H 'Connection: close'; fi
    log="$out/$name-$pair-$mode"
    wrk -t2 -c32 --latency -d1s "$url" >"$log.warmup"
    duration=5
    if [ "$name" = close ]; then duration=1; fi
    cpu=
    if [ "$layout" = simultaneous ]; then
        touch "$name-$pair-$position.ready"
        tries=0
        until [ -f "$name-$pair-$((3-position)).ready" ]; do
            tries=$((tries+1)); [ "$tries" -lt 500 ]; sleep 0.02
        done
        start=$(cpu_time)
    fi
    wrk "$@" -d"${duration}s" "$url" >"$log.log"
    if [ "$layout" = simultaneous ]; then
        cpu=$(awk -v before="$start" -v after="$(cpu_time)" 'BEGIN {print after-before}')
    fi
    if grep -E 'Socket errors|Non-2xx' "$log.log" "$log.warmup"; then exit 1; fi
    curl -fsS "$url" | grep -Fxq '{"id":42,"name":"Ada"}'
    rss=$(ps -o rss= -p "$pid" | tr -d ' ')
    kill -TERM "$pid"; wait "$pid"; pid=
    awk -v cpu="$cpu" -v row="$name,$pair,$position,$mode" -v rss="$rss" '
        $1=="99%" {p=$2} $2=="requests" {n=$1} $1=="Requests/sec:" {rate=$2}
        END {if(!rate || !p || !n)exit 1;printf "%s,%s,%s,%s,%s", row, rate, p, n, rss
             if (cpu!="") printf ",%.4f",cpu*1000000/n
             print ""}
    ' "$log.log" >"$log.row"
}
pair=1
while [ "$pair" -le 12 ]; do
    for name in reuse close; do
        offset=0; [ "$name" = reuse ] || offset=2
        # Wait for macOS client ports to recycle before fresh-connection bursts.
        if [ "$name" = close ] && [ "$(uname)" = Darwin ]; then
            while [ "$(netstat -an -p tcp | awk '/TIME_WAIT/{split($4,a,"."); if(a[5]>=49152)n++}END{print n+0}')" -gt 4000 ]; do
                sleep 3
            done
        fi
        first=off; second=on
        if [ $(((pair+offset/2)%2)) = 0 ]; then first=on; second=off; fi
        if [ "$layout" = simultaneous ]; then
            (trap 'if [ -n "$pid" ]; then kill -TERM "$pid" || true; fi' EXIT; trial "$name" "$first" 1) &
            a=$!
            (trap 'if [ -n "$pid" ]; then kill -TERM "$pid" || true; fi' EXIT; trial "$name" "$second" 2) &
            b=$!
            failed=0
            wait "$a" || failed=1
            wait "$b" || failed=1
            [ "$failed" = 0 ]
        else
            trial "$name" "$first" 1
            trial "$name" "$second" 2
        fi
        cat "$out/$name-$pair-$first.row" "$out/$name-$pair-$second.row" | tee -a "$out/results.csv"
    done
    pair=$((pair+1))
done
uptime >>"$out/environment.txt"
