#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ -n "${PG_BIN:-}" ]; then PATH="$PG_BIN:$PATH"; fi
work=$(mktemp -d /tmp/bloodline-controls.XXXXXXXX)
cleanup() {
    if [ -f "$work/data/postmaster.pid" ]; then
        pg_ctl -D "$work/data" -m immediate -w stop >/dev/null || return 1
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
export PGHOST="$work" PGUSER=controls_owner PGDATABASE=postgres
unset PGSERVICE PGHOSTADDR
initdb -D "$work/data" -U "$PGUSER" -A trust --no-locale -E UTF8 > /dev/null
pg_ctl -D "$work/data" -l "$work/server.log" -o "-k $work -h ''" -w start >/dev/null
query() { psql -XqAt -v ON_ERROR_STOP=1 "$@"; }
query -1 -f controls.sql
query -1 -f controls.sql
query -1 -f tests/setup.sql
for scenario in binding roles limits expiry rollback; do
    query -c BEGIN -f "tests/$scenario.sql" -c ROLLBACK
    echo "controls $scenario passed"
done
for id in first second; do
    [ "$(query -c "SELECT controls.propose('t','m','$id','src','dest',1,1000,'USD')")" = t ]
    [ "$(query -c "SELECT controls.approve('t','c','$id')")" = t ]
done
for n in 1 2 3 4; do
    case "$n" in 1|2) id=first ;; *) id=second ;; esac
    query -c "BEGIN; SELECT controls.consume('t','m','$id','src','dest',1,1000,'USD'); SELECT pg_sleep(0.1); COMMIT" > "$work/$n" &
    workers="${workers:-} $!"
done
for pid in $workers; do wait "$pid"; done
[ "$(grep -h '^t$' "$work"/[1-4] | wc -l)" -eq 1 ]
[ "$(grep -h '^f$' "$work"/[1-4] | wc -l)" -eq 3 ]
[ "$(query -c "SELECT spent FROM controls.spending")" = 1000 ]
[ "$(query -c "SELECT count(*) FROM controls.audit WHERE event='consumed'")" = 1 ]
echo "controls concurrent consumption passed"
