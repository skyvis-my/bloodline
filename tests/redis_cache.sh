#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
pid=
trap 'if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi; rm -rf "$tmp"' EXIT
blood build sample.redis_cache.main -o "$tmp/worker"
port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
redis-server --bind 127.0.0.1 --port "$port" --save '' --appendonly no --dir "$tmp" >"$tmp/log" 2>&1 &
pid=$!
await_line() {
    for i in $(seq 1 200); do
        if grep -q "$1" "$2"; then return; fi
        sleep 0.01
    done
    cat "$2"
    exit 1
}
await_line 'Ready to accept connections' "$tmp/log"
url="redis://127.0.0.1:$port/0"
# Confirm hot reads issue no EVALSHA, then drop only the subscriber and remove
# the stored value without a publication. Reconnection must discard old L1.
"$tmp/worker" "$url" background "$tmp" >"$tmp/background.log" 2>&1 &
probe=$!
await_line warm "$tmp/background.log"
eval_count() {
    redis-cli -p "$port" info commandstats | sed -n 's/^cmdstat_evalsha:calls=\([0-9]*\).*/\1/p'
}
ping_count() {
    redis-cli -p "$port" info commandstats | sed -n 's/^cmdstat_ping:calls=\([0-9]*\).*/\1/p'
}
pings=$(ping_count)
sleep 0.65
test "$(ping_count)" = "$pings"
before=$(eval_count)
test "$before" -gt 0
test "$(redis-cli -p "$port" script flush)" = OK
touch "$tmp/warm"
await_line read "$tmp/background.log"
test "$(eval_count)" = "$before"
test "$(redis-cli -p "$port" client kill type pubsub)" = 1
test "$(redis-cli -p "$port" del bl:4:test:d:probe)" = 1
touch "$tmp/read"
await_line reconnect "$tmp/background.log"
# One script load at startup and precisely one reload after NOSCRIPT.
test "$(redis-cli -p "$port" info commandstats | sed -n 's/^cmdstat_script|load:calls=\([0-9]*\).*/\1/p')" = 2
# Force a Redis WRONGTYPE failure while the worker holds a hot copy.
test "$(redis-cli -p "$port" set bl:4:test:d:probe incompatible)" = OK
touch "$tmp/reconnect"
wait "$probe"
python3 tests/redis_silence.py "$tmp/worker" "$port" "$tmp"
"$tmp/worker" "$url" basic
workers=""
for i in 1 2 3 4 5 6; do
    "$tmp/worker" "$url" load 2>>"$tmp/loaders" &
    workers="$workers $!"
done
for worker in $workers; do wait "$worker" || { cat "$tmp/loaders"; exit 1; }; done
test "$(grep -c loader "$tmp/loaders")" = 1
# node-lru-cache, HybridCache and cache-manager. Pause the old loader,
# mutate the key, then allow its commit while the new owner still holds the lease.
for action in cancel put clear replace; do
    "$tmp/worker" "$url" cancel
    "$tmp/worker" "$url" race "$tmp/$action.go" "$action" >"$tmp/$action.log" 2>&1 &
    worker=$!
    await_line loader "$tmp/$action.log"
    if [ "$action" = replace ]; then
        "$tmp/worker" "$url" cancel
        "$tmp/worker" "$url" replacement "$tmp/new.go" >"$tmp/new.log" 2>&1 &
        owner=$!
        await_line loader "$tmp/new.log"
    else
        "$tmp/worker" "$url" "$action"
    fi
    touch "$tmp/$action.go"
    wait "$worker" || { cat "$tmp/$action.log"; exit 1; }
    if [ "$action" = replace ]; then
        "$tmp/worker" "$url" follow &
        follower=$!
        touch "$tmp/new.go"
        wait "$owner" || { cat "$tmp/new.log"; exit 1; }
        wait "$follower"
    fi
done
"$tmp/worker" "$url" abandon 2>"$tmp/owner" &
worker=$!
await_line owner "$tmp/owner"
kill "$worker"
wait "$worker" 2>/dev/null || true
"$tmp/worker" "$url" recover
echo "Redis cache passed timeout, crash recovery, cross-worker reads, invalidation, retry, six concurrent loads and stale-loader fencing"
