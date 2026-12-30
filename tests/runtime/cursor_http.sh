#!/bin/sh
# Run inside the generated Borm workload workspace against its disposable events table.
set -eu
root=$1
cp "$root/tests/runtime/cursor_http.blood" hp/cursor_http.blood
blood build hp.cursor_http.main --dev -o cursor-server
port=$(blood run "$root/tests/runtime/free_port.blood")
reader_password=$(openssl rand -hex 24)
psql -Xq -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE cursor_reader LOGIN PASSWORD '$reader_password';
GRANT SELECT ON events TO cursor_reader;
SQL
env -u PGPASSWORD HP_PORT=$port HP_CURSOR_URL="postgresql://cursor_reader:$reader_password@127.0.0.1:$PGPORT/postgres?sslmode=disable" \
    ./cursor-server >cursor-server.log 2>&1 &
pid=$!
cleanup() {
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
}
trap cleanup EXIT
trap 'exit 1' INT TERM

request() {
    status=$(curl -q --noproxy '*' -sS --retry 5 --retry-connrefused --retry-delay 1 --max-time 5 \
        -H "Authorization: Bearer $2" -o page.json -w '%{http_code}' "http://127.0.0.1:$port/events?$3")
    if [ "$status" != "$1" ]; then
        echo "Expected $1, received $status" >&2
        cat page.json cursor-server.log >&2
        exit 1
    fi
}
page() {
    psql -XqAt -v ON_ERROR_STOP=1 -v page="$(cat page.json)" -v expected="$1" <<'SQL'
SELECT coalesce(body->>'next_cursor','end') FROM (SELECT :'page'::jsonb AS body) p
WHERE body->'items' = :'expected'::jsonb;
SQL
}
request 403 unknown 'offset=0'
request 422 test-north 'limit=1&offset=0'
request 200 test-north 'limit=2'
cursor=$(page '[{"id":99994},{"id":99996}]')
test -n "$cursor" && test "$cursor" != end || exit 1
request 422 test-south "limit=2&cursor=$cursor"
request 422 test-north "limit=2&cursor=${cursor}x"
request 200 test-north "limit=2&cursor=$cursor"
test "$(page '[{"id":99998},{"id":100000}]')" = end
# Only the two valid requests should reach the event table.
calls=$(psql -XqAt -v ON_ERROR_STOP=1 -c "SELECT sum(calls) FROM pg_stat_statements WHERE userid='cursor_reader'::regrole AND query LIKE '%events%'")
test "$calls" = 2 || { echo "Expected two event reads, got $calls"; exit 1; }
echo "Verified guarded HTTP pagination, tied keys, cursor scope and two PostgreSQL reads"
