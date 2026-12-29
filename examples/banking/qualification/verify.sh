#!/bin/sh
set -eu
cd "$(dirname "$0")"
export PATH="${PG_BIN:-$(pg_config --bindir)}:$PATH"
umask 077
work=$(mktemp -d /tmp/bloodline-recovery.XXXXXXXX)
cleanup() {
    result=$?
    for node in primary standby restored; do
        if [ -f "$work/$node/postmaster.pid" ]; then
            pg_ctl -D "$work/$node" -m immediate -w stop >/dev/null || result=1
        fi
    done
    if [ "$result" -eq 0 ]; then rm -rf "$work"
    else echo "Recovery drill failed. Inspect $work" >&2; fi
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
unset PGSERVICE PGHOSTADDR PGOPTIONS PGTARGETSESSIONATTRS
export PGHOST="$work" PGPORT=5432 PGUSER=postgres PGDATABASE=postgres PGCONNECT_TIMEOUT=5 LC_ALL=C
sql() { psql -XqAtw -v ON_ERROR_STOP=1 "$@"; }
now() { sql -c 'SELECT floor(extract(epoch FROM clock_timestamp()) * 1000)::bigint'; }
start() {
    pg_ctl -D "$work/$1" -o "-p $PGPORT" -l "$work/$1.log" -w start >/dev/null
}
backup() {
    pg_basebackup -w -D "$work/$1" -c fast -X stream
    pg_verifybackup -q "$work/$1"
}
journal() { sql -c "SELECT * FROM ledger.journal ORDER BY journal_id"; }
verify() {
    sql -f durability.sql -f reconcile.sql
    journal >"$work/actual"
    diff -u "$work/expected" "$work/actual"
}
post() {
    sql -c "SELECT '$1',ledger.post('drill','$1','MYR','a','b',$2)" >>"$work/acks"
    [ "$(sql -c "SELECT count(*) FROM ledger.journal WHERE tenant='drill' AND command_id='$1' AND currency='MYR' AND debit_account='a' AND credit_account='b' AND amount=$2 AND reverses IS NULL")" = 1 ]
    sql -c "SELECT command_id,journal_id FROM ledger.journal ORDER BY command_id" >"$work/keys"
    sort -t "|" -k1,1 -k2,2 -u "$work/acks" >"$work/unique"
    diff -u "$work/unique" "$work/keys"
    journal >"$work/expected"
}
await_query() {
    attempts=0
    until [ "$(sql -c "$1")" = t ]; do
        attempts=$((attempts+1))
        if [ "$attempts" -ge 150 ]; then echo "Timed out waiting for $1" >&2; exit 1; fi
        sleep 0.1
    done
}
initdb -D "$work/primary" -U postgres --locale=C -E UTF8 --auth-local=trust --auth-host=reject >/dev/null
cat >>"$work/primary/postgresql.conf" <<CONF
listen_addresses = ''
unix_socket_directories = '$work'
statement_timeout = '20s'
timezone = 'UTC'
CONF
start primary
sql -1 -f ../../../extensions/ledger/tests/install.sql
sql -f durability.sql
begin=$(now)
clients=
for worker in 1 2 3 4 5 6 7 8; do
    sql -v worker="$worker" -f race.sql >"$work/client.$worker" &
    clients="$clients $!"
done
for client in $clients; do wait "$client"; done
cat "$work"/client.* >"$work/acks"
acknowledged=$(wc -l <"$work/acks")
[ "$acknowledged" -eq 136 ]
post crash 13
[ "$(wc -l <"$work/unique")" -eq 130 ]
race_ms=$(($(now)-begin))

# Interrupt an uncommitted posting after it has acquired both legs.
PGAPPNAME=unfinished sql -c "BEGIN; SELECT ledger.post('drill','unfinished','MYR','a','b',1); SELECT pg_sleep(15)" >"$work/unfinished.log" 2>&1 &
unfinished=$!
await_query "SELECT EXISTS (SELECT FROM pg_stat_activity WHERE application_name='unfinished' AND wait_event='PgSleep')"
begin=$(now)
pg_ctl -D "$work/primary" -m immediate -w stop >/dev/null
if wait "$unfinished"; then echo "Unfinished client unexpectedly succeeded" >&2; exit 1; fi
start primary
verify
crash_ms=$(($(now)-begin))

backup standby
touch "$work/standby/standby.signal"
echo "primary_conninfo = 'host=$work port=5432 user=postgres application_name=drill'" >>"$work/standby/postgresql.conf"
(PGPORT=5433; start standby)
sql -c "ALTER SYSTEM SET synchronous_standby_names = 'drill'"
sql -c "SELECT pg_reload_conf()" >/dev/null
await_query "SELECT EXISTS (SELECT FROM pg_stat_replication WHERE application_name='drill' AND state='streaming' AND sync_state='sync')"
(export PGOPTIONS="-c synchronous_commit=remote_apply"; post failover 27)
[ "$(sql -p 5433 -c "SELECT pg_is_in_recovery() AND EXISTS (SELECT FROM ledger.journal WHERE tenant='drill' AND command_id='failover')")" = t ]
begin=$(now)
pg_ctl -D "$work/primary" -m immediate -w stop >/dev/null
status=0
pg_ctl -D "$work/primary" status >/dev/null || status=$?
[ "$status" -eq 3 ]
[ ! -e "$work/.s.PGSQL.5432" ]
mv "$work/primary" "$work/fenced"
PGPORT=5433
pg_ctl -D "$work/standby" -w promote >/dev/null
await_query "SELECT NOT pg_is_in_recovery()"
verify
sql -f retry.sql
verify
post promoted 31
promotion_ms=$(($(now)-begin))

backup snapshot
begin=$(now)
pg_ctl -D "$work/standby" -m fast -w stop >/dev/null
PGPORT=5434
cp -R "$work/snapshot" "$work/restored"
start restored
verify
post restored 37
verify
restore_ms=$(($(now)-begin))
# Reject clock regressions and recovery phases outside the local five-minute budget.
for duration in "$crash_ms" "$promotion_ms" "$restore_ms"; do
    if [ "$duration" -lt 0 ] || [ "$duration" -gt 300000 ]; then
        echo "Recovery phase outside 0..300000 ms: $duration" >&2; exit 1
    fi
done
sql -v race="$race_ms" -v crash="$crash_ms" -v promotion="$promotion_ms" -v restore="$restore_ms" \
    -v acknowledgements="$acknowledged" -v unique="$(wc -l <"$work/unique")" -f report.sql
