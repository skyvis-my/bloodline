#!/bin/sh
# Only called with the private directory created by verify.sh. Refuse to stop
# anything unless this exact disposable database is serving our connection.
set -eu
work=$1
db() { psql -XqAt -v ON_ERROR_STOP=1 "$@"; }
[ -d "$work/archive" ]
[ "$(db -c 'SHOW data_directory')" -ef "$work/db" ]
[ "$(db -c 'SHOW archive_mode')" = on ]
[ "$PGHOST" = 127.0.0.1 ]
[ "$PGUSER" = hp_test ]
createdb -T postgres pitr_test
export PGDATABASE=pitr_test
db -f seed.sql
db -f identity_seed.sql
db <<'SQL'
INSERT INTO hp.approval_policies VALUES ('t','MYR',1,100,2,3600);
INSERT INTO hp.instructions (tenant,id,maker,src,dst,currency,amount)
VALUES ('t','later','maker','a','b','MYR',200), ('t','interrupted','maker','a','b','MYR',100);
SQL
for id in i later interrupted; do
    [ "$(db -c "SET ROLE hp_checker; SELECT hp.approve('t','$id','checker')")" = pending ]
    [ "$(db -c "SET ROLE hp_checker; SELECT hp.approve('t','$id','other')")" = approved ]
done

# No posting exists in the base backup. Recovery must actually replay archived WAL.
pg_basebackup -D "$work/point" -X stream -c fast
pg_verifybackup "$work/point"
post() {
    db -c "SET ROLE hp_api; SELECT hp.post_verified('t','$1','fixture','subject-1','key-$1')"
}
status() {
    db -c "SET ROLE hp_api; SELECT hp.status_verified('t','$1','fixture','subject-1','key-$1')"
}
snapshot() {
    # Compare all persisted application tables in a consistent, deterministic order.
    db <<'SQL'
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SELECT format('SELECT %L, coalesce(jsonb_agg(to_jsonb(r) ORDER BY to_jsonb(r)), ''[]''::jsonb) FROM hp.%I r',
              tablename, tablename)
FROM pg_tables WHERE schemaname='hp' ORDER BY tablename
\gexec
COMMIT;
SQL
}
state() {
    db -c "SELECT (SELECT string_agg(balance::text,',' ORDER BY id) FROM hp.accounts),
        (SELECT count(*) FROM hp.receipts), (SELECT count(*) FROM hp.journal),
        (SELECT count(*) FROM hp.audit WHERE event='posted'), (SELECT count(*) FROM hp.outbox),
        (SELECT count(*) FROM hp.reconciliation)"
}
[ "$(state)" = '1000,0|0|0|0|0|0' ]
[ "$(post i)" = posted ]
[ "$(state)" = '600,400|1|2|1|1|0' ]
snapshot > "$work/before-target"
db -c "SELECT pg_create_restore_point('hp_after_first')" >/dev/null
[ "$(post later)" = posted ]
[ "$(state)" = '400,600|2|4|2|2|0' ]
snapshot > "$work/after-target"
segment=$(db -c 'SELECT pg_walfile_name(pg_switch_wal())')
tries=0
until [ -s "$work/archive/$segment" ]; do
    tries=$((tries+1))
    if [ "$tries" -ge 150 ]; then tail -20 "$work/log"; exit 1; fi
    sleep 0.1
done

# Terminate the disposable server after a third debit has executed but before
# its transaction can commit. Keep the client alive until the server goes down.
python3 - "$work" <<'PY'
import subprocess, sys
with subprocess.Popen(["psql", "-XqAt", "-v", "ON_ERROR_STOP=1"],
                      stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as client:
    client.stdin.write("""BEGIN; SET LOCAL ROLE hp_api;
SELECT hp.post_verified('t','interrupted','fixture','subject-1','key-interrupted');
""")
    client.stdin.flush()
    if client.stdout.readline().strip() != "posted":
        raise RuntimeError("could not stage uncommitted posting")
    subprocess.run(["pg_ctl", "-D", sys.argv[1]+"/db", "-m", "immediate", "-w", "stop"],
                   check=True, timeout=30, stdout=subprocess.DEVNULL)
    client.communicate(timeout=5)
PY
pg_ctl -D "$work/db" -l "$work/log" -o "-h 127.0.0.1 -p $PGPORT -k $work" -w start >/dev/null
[ "$(status interrupted)" = unresolved ]
[ "$(post later)" = replayed ]
snapshot > "$work/after-restart"
cmp "$work/after-target" "$work/after-restart"
echo 'Immediate shutdown retained two committed postings and discarded the in-flight debit'

# Restore only the verified base and its archive. This branch must never write
# into the source archive or use the primary as a streaming fallback.
point_port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
cat >> "$work/point/postgresql.auto.conf" <<CONF
archive_mode = off
restore_command = 'cp "$work/archive/%f" "%p"'
recovery_target_name = 'hp_after_first'
recovery_target_action = 'promote'
CONF
touch "$work/point/recovery.signal"
pg_ctl -D "$work/point" -l "$work/point.log" -o "-h 127.0.0.1 -p $point_port -k $work" -w start >/dev/null || {
    tail -20 "$work/point.log"; exit 1
}
(
    export PGPORT=$point_port
    tries=0
    until [ "$(db -c 'SELECT pg_is_in_recovery()')" = f ]; do
        tries=$((tries+1))
        if [ "$tries" -ge 100 ]; then tail -20 "$work/point.log"; exit 1; fi
        sleep 0.1
    done
    [ "$(db -c 'SHOW data_directory')" -ef "$work/point" ]
    [ "$(db -c 'SET ROLE hp_api; SELECT hp.api_ready() AND hp.quorum_ready()')" = t ]
    [ "$(status i)" = confirmed ]
    [ "$(status later)" = unresolved ]
    [ "$(status interrupted)" = unresolved ]
    [ "$(post i)" = replayed ]
    [ "$(state)" = '600,400|1|2|1|1|0' ]
    snapshot > "$work/restored-target"
    cmp "$work/before-target" "$work/restored-target"
)
pg_ctl -D "$work/point" -m fast -w stop >/dev/null
[ "$(status later)" = confirmed ]
snapshot > "$work/still-primary"
cmp "$work/after-target" "$work/still-primary"
echo 'Named restore point retained the first receipt, excluded the later debit and left the primary intact'
export PGDATABASE=postgres
dropdb pitr_test
