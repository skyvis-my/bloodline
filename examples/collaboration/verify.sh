#!/bin/sh
# Exercise the real listener with fresh, process-local identities.
set -eu
cd "$(dirname "$0")/../.."
umask 077
tmp=$(mktemp -d)
server=
cleanup() {
    if [ -n "$server" ]; then
        kill "$server" 2>/dev/null || true
        wait "$server" 2>/dev/null || true
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
sh examples/collaboration/run.sh build "$tmp/server"
COLLAB_PORT=$(blood run tests/runtime/free_port.blood)
COLLAB_MEMBER_TOKEN=$(openssl rand -hex 32)
COLLAB_MODERATOR_TOKEN=$(openssl rand -hex 32)
export COLLAB_PORT COLLAB_MEMBER_TOKEN COLLAB_MODERATOR_TOKEN
printf 'Authorization: Bearer %s\n' "$COLLAB_MEMBER_TOKEN" > "$tmp/member"
printf 'Authorization: Bearer %s\n' "$COLLAB_MODERATOR_TOKEN" > "$tmp/moderator"
"$tmp/server" >"$tmp/log" 2>&1 &
server=$!
base="http://127.0.0.1:$COLLAB_PORT/channels"
request() {
    expected=$1
    path=$2
    shift 2
    : > "$tmp/body"
    got=$(curl -q --noproxy '*' --max-time 5 -sS -D "$tmp/headers" -o "$tmp/body" -w '%{http_code}' "$base/$path" "$@")
    if [ "$got" != "$expected" ]; then
        echo "$path expected $expected, got $got" >&2
        cat "$tmp/body" "$tmp/log" >&2
        exit 1
    fi
}
member() { request "$@" -H "@$tmp/member"; }
etag() { awk 'tolower($1) == "etag:" {sub(/\r$/, "", $2); print $2}' "$tmp/headers"; }
curl -q --noproxy '*' --max-time 5 --retry 3 --retry-connrefused -s -o /dev/null "$base/team/posts" || { cat "$tmp/log"; exit 1; }
request 403 team/posts
member 403 staff/posts -H 'If-None-Match: *'
member 200 team/posts
test "$(cat "$tmp/body")" = '[]'
prior=$(etag)
test -n "$prior"
member 304 team/posts -H "If-None-Match: $prior"
test ! -s "$tmp/body"
create() { member "$1" team/posts -H 'Content-Type: application/json' -H 'Idempotency-Key: first' --data "$2"; }
create 201 '{"text":"hello"}'
cp "$tmp/body" "$tmp/post"
create 201 '{"text":"hello"}'
cmp "$tmp/post" "$tmp/body"
grep -iq '^Idempotency-Replayed: true' "$tmp/headers"
create 409 '{"text":"other"}'
member 200 team/posts -H "If-None-Match: $prior"
test "$(cat "$tmp/body")" = "[$(cat "$tmp/post")]"
test "$(etag)" != "$prior"
member 200 'team/search?q=hello&limit=1'
test "$(cat "$tmp/body")" = "[$(cat "$tmp/post")]"
edit() { member "$1" team/posts/1 -X PATCH -H 'If-Match: "1"' -H 'Content-Type: application/json' --data '{"text":"updated"}'; }
edit 200
edit 412
member 403 team/posts/1 -X DELETE -H 'If-Match: "2"'
member 200 team/posts
grep -q updated "$tmp/body"
request 204 team/posts/1 -H "@$tmp/moderator" -X DELETE -H 'If-Match: "2"'
member 200 team/posts
test "$(cat "$tmp/body")" = '[]'
create 410 '{"text":"hello"}'
request 403 'team/events?after=0'
member 403 'staff/events?after=0'
member 422 'team/events?after=4'
# Keep two real streams open while unrelated requests run.
stream() {
    curl -q --noproxy '*' --max-time 10 -fsSN -H "@$tmp/member" "$base/team/events?after=$2" > "$tmp/$1"
}
stream first 0 &
first=$!
stream second 0 &
second=$!
tries=0
until grep -q deleted "$tmp/first" 2>/dev/null && grep -q deleted "$tmp/second" 2>/dev/null; do
    tries=$((tries + 1))
    if [ "$tries" -gt 100 ]; then cat "$tmp/log" "$tmp/first" "$tmp/second"; exit 1; fi
    sleep 0.02
done
member 503 'team/events?after=0'
grep -iq '^Retry-After: 1' "$tmp/headers"
member 200 team/posts
member 200 'team/search?q=hello&limit=1'
test "$(cat "$tmp/body")" = '[]'
member 201 team/posts -H 'Content-Type: application/json' -H 'Idempotency-Key: second' --data '{"text":"live"}'
wait "$first"
wait "$second"
for action in edited deleted; do test "$(grep -c "^event: *$action" "$tmp/first")" = 1; done
for file in first second; do
    test "$(grep -c '^event: *created' "$tmp/$file")" = 2
    grep -q '^id: *4' "$tmp/$file"
done
# Both completed streams release their slots. Resume strictly after the last seen ID.
stream resumed_first 3 &
first=$!
stream resumed_second 3 &
second=$!
wait "$first"
wait "$second"
for file in resumed_first resumed_second; do
    test "$(grep -c '^event:' "$tmp/$file")" = 1
    grep -q '^id: *4$' "$tmp/$file"
done
grep -q '^posts.moderate 403' "$tmp/log"
grep -q '^posts.moderate 204' "$tmp/log"
member 200 team/uploads -H 'Content-Type: application/octet-stream' --data-binary 'abc'
grep -q '"bytes":3' "$tmp/body"
head -c 65537 /dev/zero > "$tmp/oversized"
member 413 team/uploads -H 'Content-Type: application/octet-stream' --data-binary "@$tmp/oversized"
member 200 team/posts
echo "Collaboration HTTP checks passed"
