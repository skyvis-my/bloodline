#!/bin/sh
set -eu
case "$*" in ""|--finance|--borm|--multi-tenant|--sql|--migrations|--starters|--bench|--workloads|--pool|--recovery) ;; *) echo "usage: sh verify.sh [--finance|--borm|--multi-tenant|--sql|--migrations|--starters|--bench|--workloads|--pool|--recovery]" >&2; exit 2;; esac
if [ "${1:-}" = --bench ]; then
    exec 3>&1
    exec >&2
fi
cd "$(dirname "$0")"
base=$PWD
# Both standalone packages ship the same policy with their own namespace.
sed '1s/namespace borm_db/namespace bloodline_borm/' session/workload.blood | cmp - runtime/workload.blood
sed '1s/namespace borm_db/namespace bloodline_borm/' session/local.blood | cmp - runtime/local.blood
if [ "$#" = 0 ] || [ "$1" = --borm ]; then
    # The Borm adapters alone own driver dependencies. Check application
    # packages as well as helpers, including generated and worker sources.
    if find ../../examples ../critical/runtime ../auth/postgres commerce/app ../../tests \
        -type f -name '*.blood' ! -path '*/vendor/*' ! -path '*/node_modules/*' \
        -exec grep -nHE '(^|[^a-zA-Z0-9_])(pg\.(Conn|Config|Param|QueryResult|Error|connect|ServerError)|sql\.pg\.|name: "(pg|sql.pg)")' {} + | grep .; then
        echo "Use Borm sessions and bound statements for application persistence" >&2
        exit 1
    fi
    set -- store/*.blood runtime/queries.blood runtime/request_context.blood hp/*.blood starter/*.in starter/projects/*.in ../../examples/critical/*.in ../../examples/critical/enforcement.blood ../critical/service/*.in ../critical/service/*/*.in \
        ../critical/runtime/core.blood ../critical/runtime/key.blood ../critical/runtime/decision.blood
    if grep -nE '(^|[^"a-zA-Z_])(pg\.|sql\.(pg|tx|query|exec|Db\.)|sql")|name: "(pg|sql.pg)"' "$@"; then
        echo "use the Borm runtime for application persistence" >&2
        exit 1
    fi
    work=$(mktemp -d /tmp/hp.XXXXXXXX)
    trap 'rm -rf "$work"' EXIT
    sh verify_starters.sh "$work" --borm
    exit 0
fi
if [ "$1" = --finance ]; then shift; fi
work=$(mktemp -d /tmp/hp.XXXXXXXX)
export PATH="${PG_BIN:-/opt/homebrew/opt/postgresql@18/bin}:$PATH"
cleanup() {
    if [ -f "$work/point/postmaster.pid" ]; then
        pg_ctl -D "$work/point" -m fast -w stop >/dev/null || return 1
    fi
    if [ -f "$work/standby/postmaster.pid" ]; then
        pg_ctl -D "$work/standby" -m fast -w stop >/dev/null || return 1
    fi
    if [ -f "$work/db/postmaster.pid" ]; then
        pg_ctl -D "$work/db" -m fast -w stop >/dev/null || return 1
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
if [ "${1:-}" != --workloads ] && [ "${1:-}" != --sql ] && [ "${1:-}" != --borm ] && [ "${1:-}" != --multi-tenant ]; then
    sh fetch-cli.sh "$work/borm-src"
    borm="$work/borm-src/bin/borm"
    export HP_BORM_CLI="$borm"
fi
if [ "$#" = 0 ] || [ "$1" = --bench ] || [ "$1" = --pool ]; then
    cp -R hp runtime workspace.blood package.lock ../../bloodline "$work/"
    cp -R finance/hp/. "$work/hp/"
    cd "$work"
    blood pkg fetch
    blood check
    blood lint
    blood test bloodline_borm
    blood test hp
    if [ "${1:-}" = --bench ]; then
        cp "$base/finance/bench/client.in" hp/main.blood
        blood check
    elif [ "${1:-}" = --pool ]; then
        sed -e "/^priv fn verify(/r $base/finance/bench/pool.in" -e '/^priv fn verify(/d' "$base/finance/bench/finance.in" > hp/main.blood
        blood check
    fi
    blood build hp.main --release -o "$work/run"
fi
port=$(blood run "$base/../../tests/runtime/free_port.blood")
password=$(openssl rand -hex 24)
printf '%s\n' "$password" > "$work/password"
initdb -D "$work/db" -U hp_test -A scram-sha-256 --pwfile="$work/password" --locale=C -E UTF8 >/dev/null
if [ "$#" = 0 ] || [ "$1" = --recovery ]; then
    mkdir "$work/archive"
    cat >> "$work/db/postgresql.conf" <<CONF
archive_mode = on
archive_command = 'cp "%p" "$work/archive/%f.tmp" && mv "$work/archive/%f.tmp" "$work/archive/%f"'
CONF
fi
if [ "${1:-}" = --workloads ]; then
    echo "shared_preload_libraries = 'pg_stat_statements'" >> "$work/db/postgresql.conf"
fi
pg_ctl -D "$work/db" -l "$work/log" -o "-h 127.0.0.1 -p $port -k $work" -w start >/dev/null
export PGHOST=127.0.0.1 PGPORT=$port PGUSER=hp_test PGPASSWORD=$password PGDATABASE=postgres
export HP_TEST_URL="postgresql://hp_test:$password@127.0.0.1:$port/postgres?sslmode=disable"
db() { psql -XqAt -v ON_ERROR_STOP=1 "$@"; }
cd "$base"
unset HP_POOL_SIZE HP_POOL_WAIT_MS HP_HTTP_WORKERS HP_PORT
if [ "${1:-}" = --workloads ]; then
    db -c 'CREATE EXTENSION pg_stat_statements; CREATE TABLE stock(id bigint PRIMARY KEY)'
    cli=$base/../../bloodline-cli
    "$cli" new "$work/linear" --with critical
    "$cli" new "$work/generated" --starter borm
    cp finance/bench/workloads.in "$work/linear/api/workloads.blood"
    cp finance/bench/governed.in "$work/generated/hp/governed.blood"
    cd "$work/linear"
    blood pkg fetch --frozen
    blood check
    blood test borm_db
    blood build api.workloads.main -o "$work/linear-test"
    "$work/linear-test" > "$work/table.sql"
    db -f "$work/table.sql"
    test "$(db -c "SELECT 'fillfactor=75'=ANY(reloptions) FROM pg_class WHERE oid='stock'::regclass")" = t
    cd "$work/generated"
    blood pkg fetch --frozen
    blood check
    blood test bloodline_borm
    SORT_ID=$(db -c "SELECT queryid FROM pg_stat_statements WHERE query LIKE 'SELECT sum(sorted.borm_sort)%'")
    export SORT_ID
    blood build hp.governed.main -o "$work/governed"
    db <<'SQL'
CREATE TABLE events(tenant text NOT NULL,created_at bigint NOT NULL,id bigint PRIMARY KEY);
INSERT INTO events SELECT CASE WHEN n%2=0 THEN 'north' ELSE 'south' END, n/10, n FROM generate_series(1,100000) n;
ANALYZE events;
SQL
    createdb secondary
    db -d secondary -c "CREATE TABLE events(tenant text,created_at bigint,id bigint); INSERT INTO events VALUES ('north',1,42),('south',1,41)"
    export SECONDARY_URL="postgresql://hp_test:$password@127.0.0.1:$port/secondary?sslmode=disable"
    "$work/governed" > "$work/index.sql"
    db -f "$work/index.sql"
    sh "$base/../../tests/runtime/cursor_http.sh" "$base/../.."
    db -c "EXPLAIN (ANALYZE,BUFFERS,FORMAT JSON) SELECT id FROM events WHERE tenant='north' ORDER BY created_at,id LIMIT 20 OFFSET 45000" > "$work/offset.json"
    db -c "EXPLAIN (ANALYZE,BUFFERS,FORMAT JSON) SELECT id FROM events WHERE tenant='north' AND (created_at,id)>(9000,90000) ORDER BY created_at,id LIMIT 20" > "$work/seek.json"
    "$cli" db analyze "$work/seek.json"
    "$cli" db explain "$work/seek.json" > "$work/explain.txt"
    cat "$work/explain.txt"
    grep -q 'index_condition=true' "$work/explain.txt"
    if grep -q north "$work/explain.txt"; then exit 1; fi
    status=0
    "$cli" db verify "$work/explain.txt" || status=$?
    test "$status" = 2
    "$cli" db recommend "$work/offset.json"
    status=0
    "$cli" db verify "$work/offset.json" 10000 || status=$?
    test "$status" = 1
    "$cli" db verify "$work/seek.json" 10000
    test "$(db -c "SELECT array_agg(id ORDER BY id) FROM (SELECT id FROM events WHERE tenant='north' ORDER BY created_at,id LIMIT 20 OFFSET 45000) a")" = "$(db -c "SELECT array_agg(id ORDER BY id) FROM (SELECT id FROM events WHERE tenant='north' AND (created_at,id)>(9000,90000) ORDER BY created_at,id LIMIT 20) b")"
    echo "Verified admission, workload settings, tenant isolation and table migration"
    exit 0
fi
if [ "${1:-}" = --multi-tenant ]; then
    cli=$base/../../bloodline-cli
    # Exercise isolation without relying on the cluster owner's superuser rights.
    db -c "CREATE ROLE isolation_admin LOGIN CREATEDB CREATEROLE PASSWORD '$password'"
    admin_url="postgresql://isolation_admin:$password@127.0.0.1:$port/postgres?sslmode=disable"
    unset HP_TEST_URL PGPASSWORD PGUSER PGDATABASE PGHOST PGPORT HP_ISOLATION_DATABASE_URL
    "$cli" new "$work/tenant" --with multi-tenant
    cd "$work/tenant"
    blood pkg fetch --frozen
    "$cli" extensions list | grep -F 'multi-tenant: enabled'
    for name in multi-tenant borm; do
        if "$cli" extensions disable "$name" 2>"$work/refusal"; then exit 1; fi
        grep -F 'requires a schema migration' "$work/refusal"
    done
    grep -Fx multi-tenant .bloodline-extensions
    "$cli" policy check
    blood test hp
    HP_TEST_DATABASE_URL="$admin_url" "$cli" test isolation
    exit 0
fi
if [ "${1:-}" = --starters ]; then
    db <<SQL
CREATE ROLE hp_api NOLOGIN;
CREATE ROLE hp_app LOGIN PASSWORD '$password' IN ROLE hp_api;
SQL
    sh verify_starters.sh "$work"
    exit 0
fi
cd "$base/finance"
db -f roles.sql
if [ "${1:-}" = --sql ]; then
    { echo 'BEGIN;'; cat sql/*.sql; echo 'COMMIT;'; } | db
else
    export BORM_DB_URL="$HP_TEST_URL"
    migrate() {
        report="$work/$1.json"
        shift
        "$borm" migrate --json "$@" > "$report" || { cat "$report"; exit 1; }
    }
    if [ "${1:-}" = --migrations ]; then
        mkdir "$work/previous"
        cp sql/[012]*.sql sql/3[01]_*.sql "$work/previous/"
        migrate previous --directory "$work/previous" --allow-destructive
        db -f seed.sql
        [ "$(db -c "SELECT hp.approve('t','i','checker')")" = approved ]
        [ "$(db -c "SELECT hp.post('t','i','maker','previous')")" = posted ]
        "$borm" migrate --directory sql --dry-run --json > "$work/preview.json" || {
            [ "$?" = 5 ] || { cat "$work/preview.json"; exit 1; }
        }
        blood run checks/verify_migrations.blood -- preview "$work"
        migrate upgrade --directory sql --allow-destructive
        db -f identity_seed.sql
        [ "$(db -c "SET ROLE hp_api; SELECT hp.post_verified('t','i','fixture','subject-1','previous')")" = replayed ]
        [ "$(db -c "SET ROLE hp_api; SELECT hp.status_verified('t','i','fixture','subject-1','previous')")" = confirmed ]
        [ "$(db -c "SELECT balance FROM hp.accounts WHERE id='a'")" = 600 ]
        echo 'Upgrade preserved a committed posting and receipt'
    else
        migrate first --directory sql --allow-destructive
    fi
    migrate repeat --directory sql
    blood run checks/verify_migrations.blood -- results "$work"
fi
if [ "${1:-}" = --migrations ]; then
    createdb clean
    export PGDATABASE=clean
    export BORM_DB_URL="postgresql://$PGUSER:$PGPASSWORD@127.0.0.1:$PGPORT/clean?sslmode=disable"
    migrate clean --directory sql --allow-destructive
fi
if [ "${1:-}" = --bench ]; then
    db <<SQL
CREATE ROLE hp_bench LOGIN PASSWORD '$password' IN ROLE hp_api;
ALTER SYSTEM SET log_lock_waits = on;
ALTER SYSTEM SET deadlock_timeout = '5ms';
SELECT pg_reload_conf();
SQL
    blood run bench/run.blood -- "$work" >&3
    exit 0
fi
if [ "${1:-}" = --pool ]; then
    db -f seed.sql
    db -f identity_seed.sql
    db <<SQL
CREATE ROLE hp_load LOGIN PASSWORD '$password' IN ROLE hp_api;
INSERT INTO hp.instructions (tenant,id,maker,src,dst,currency,amount)
VALUES ('t','other','maker','a','b','MYR',100);
SELECT hp.approve('t','i','checker'), hp.approve('t','other','checker');
SQL
    blood run checks/verify_pool.blood -- "$work/run"
    exit 0
fi
if [ "$#" = 0 ] || [ "$1" = --recovery ]; then
    sh verify_recovery.sh "$work"
    if [ "$#" != 0 ]; then exit 0; fi
fi
for file in cases/*/*.sql; do
    echo "$file"
    { echo 'BEGIN; SET LOCAL search_path=hp,pg_catalog;'; cat seed.sql identity_seed.sql "$file"; echo 'SET CONSTRAINTS ALL IMMEDIATE; ROLLBACK;'; } | db
done
[ "$#" = 0 ] || exit 0
db -f seed.sql
db -f identity_seed.sql
createdb -T postgres quorum_test
blood run checks/verify_quorum.blood
dropdb quorum_test
createdb -T postgres key_race
blood run checks/verify_conflict.blood
dropdb key_race
sh verify_delivery.sh
for phase in before after; do
    createdb -T postgres "cut_$phase"
    [ "$(db -d "cut_$phase" -c "SELECT hp.approve('t','i','checker')")" = approved ]
    blood run checks/verify_commit.blood -- "$work/run" "$phase"
    evidence=$(db -d "cut_$phase" -c "SELECT
        (SELECT balance FROM hp.accounts WHERE id='a'),
        (SELECT balance FROM hp.accounts WHERE id='b'),
        (SELECT count(*) FROM hp.receipts),
        (SELECT count(*) FROM hp.journal),
        (SELECT count(*) FROM hp.audit WHERE event='posted'),
        (SELECT count(*) FROM hp.outbox),
        (SELECT count(*) FROM hp.reconciliation)")
    case "$phase:$evidence" in
        'before:1000|0|0|0|0|0|0'|'after:600|400|1|2|1|1|0') ;;
        *) echo "Unexpected $phase COMMIT state: $evidence" >&2; exit 1 ;;
    esac
    echo "Connection cut $phase COMMIT verified with one posting attempt and two status reads"
    dropdb "cut_$phase"
done
HP_TEST_CUT= "$work/run"
[ "$(db -c "SELECT count(*) FROM hp.outbox WHERE instruction='http' AND delivered_at IS NOT NULL")" = 1 ]
[ "$(db -c "SELECT balance FROM hp.accounts WHERE tenant='t' AND id='a'")" = 600 ]
[ "$(db -c "SELECT count(*) FROM hp.receipts WHERE instruction='http' AND request_id='first'")" = 1 ]
echo "HTTP posting, replay and outbox verified"
db <<'SQL'
INSERT INTO hp.instructions VALUES ('t','j','maker','a','b','MYR',400,null,false);
SELECT hp.approve('t','i','checker'), hp.approve('t','j','checker');
SQL
pids=""
for n in 1 2 3 4 5 6 7 8; do
    for id in i j; do
        db -c "SELECT hp.post('t','$id','maker','race-$id')" > "$work/result-$n-$id" &
        pids="$pids $!"
    done
done
for pid in $pids; do wait "$pid"; done
cat "$work"/result-* > "$work/results"
[ "$(grep -cx posted "$work/results")" = 1 ]
[ "$(grep -cx replayed "$work/results")" = 7 ]
[ "$(grep -cx insufficient "$work/results")" = 8 ]
[ "$(db -c "SELECT string_agg(balance::text,',' ORDER BY id) FROM hp.accounts WHERE tenant='t'")" = 200,800 ]
[ "$(db -c 'SELECT count(*) FROM hp.discrepancies')" = 0 ]
[ "$(db -c 'SELECT count(*) FROM hp.journal')" = 4 ]
echo '16 concurrent submissions verified'

db <<'SQL'
INSERT INTO hp.approval_policies VALUES ('t','MYR',1,300,2,3600);
INSERT INTO hp.instructions (tenant,id,maker,src,dst,currency,amount)
VALUES ('t','recovery','maker','b','a','MYR',300);
SQL
[ "$(db -c "SET ROLE hp_checker; SELECT hp.approve('t','recovery','checker')")" = pending ]
[ "$(db -c "SET ROLE hp_checker; SELECT hp.approve('t','recovery','other')")" = approved ]
[ "$(db -c "SET ROLE hp_api; SELECT hp.post_verified('t','recovery','fixture','subject-1','quorum')")" = posted ]

pg_dump -Fc -f "$work/ledger.dump"
createdb recovered
pg_restore --exit-on-error -d recovered "$work/ledger.dump"
snapshot() {
    db -d "$1" -c "SELECT jsonb_build_object(
        'accounts',(SELECT jsonb_agg(a ORDER BY tenant,id) FROM hp.accounts a),
        'policies',(SELECT jsonb_agg(p ORDER BY tenant,currency,version) FROM hp.approval_policies p),
        'approvals',(SELECT jsonb_agg(a ORDER BY tenant,instruction) FROM hp.approvals a),
        'votes',(SELECT jsonb_agg(v ORDER BY vote) FROM hp.approval_votes v),
        'decisions',(SELECT jsonb_agg(d ORDER BY tenant,instruction) FROM hp.approval_decisions d),
        'journal',(SELECT jsonb_agg(j ORDER BY tenant,instruction,account) FROM hp.journal j),
        'audit',(SELECT jsonb_agg(a ORDER BY tenant,instruction,event) FROM hp.audit a),
        'receipts',(SELECT jsonb_agg(r ORDER BY tenant,actor,request_id) FROM hp.receipts r),
        'outbox',(SELECT jsonb_agg(o ORDER BY tenant,instruction) FROM hp.outbox o))"
}
snapshot postgres > "$work/primary.json"
snapshot recovered > "$work/restored.json"
cmp "$work/primary.json" "$work/restored.json"
[ "$(db -d recovered -c 'SELECT count(*) FROM hp.reconciliation')" = 0 ]
[ "$(db -d recovered -c "SET ROLE hp_api; SELECT hp.post_verified('t','recovery','fixture','subject-1','quorum')")" = replayed ]
echo 'Logical restore matched quorum decisions, votes, balances, journal, audit, receipts and outbox'

standby_port=$(blood run "$base/../../tests/runtime/free_port.blood")
pg_basebackup -D "$work/standby" -R -X stream -c fast
pg_ctl -D "$work/standby" -l "$work/standby.log" -o "-c archive_mode=off -h 127.0.0.1 -p $standby_port -k $work" -w start >/dev/null
db <<'SQL'
INSERT INTO hp.instructions (tenant,id,maker,src,dst,currency,amount)
VALUES ('t','promote','maker','a','b','MYR',100);
SELECT hp.approve('t','promote','checker');
SQL
[ "$(db -c "SELECT hp.post('t','promote','maker','promote-key')")" = posted ]
lsn=$(db -c 'SELECT pg_current_wal_flush_lsn()')
tries=0
until [ "$(db -p "$standby_port" -c "SELECT pg_is_in_recovery() AND pg_last_wal_replay_lsn() >= '$lsn'::pg_lsn")" = t ]; do
    tries=$((tries + 1))
    if [ "$tries" -ge 100 ]; then tail -15 "$work/standby.log"; exit 1; fi
    sleep 0.1
done
snapshot postgres > "$work/committed.json"
pg_ctl -D "$work/db" -m fast -w stop >/dev/null
pg_ctl -D "$work/standby" -w promote >/dev/null
export PGPORT=$standby_port
[ "$(db -c "SELECT hp.post('t','promote','maker','promote-key')")" = replayed ]
snapshot postgres > "$work/promoted.json"
cmp "$work/committed.json" "$work/promoted.json"
[ "$(db -c 'SELECT count(*) FROM hp.reconciliation')" = 0 ]
echo 'Promoted a caught-up standby and replayed the committed request without a second debit'
