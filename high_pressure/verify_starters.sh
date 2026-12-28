#!/bin/sh
# Called by verify.sh inside its disposable database cluster.
set -eu
work=$1
mode=${2:-}
root=$(cd .. && pwd)
cli=$root/bloodline-cli
borm=${HP_BORM_CLI:-}
pid=
stop() {
    if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; pid=; fi
}
trap stop EXIT
trap 'exit 1' INT TERM
"$cli" --dry-run new "$work/dry" --profile high-pressure --critical
[ ! -e "$work/dry" ]
if "$cli" new "$work/dry" --profile high-pressure --db sqlite; then exit 1; fi
[ ! -e "$work/dry" ]
if [ "$mode" = --borm ]; then
    if "$cli" new "$work/state" --profile high-pressure --state-only; then
        echo "State-only accepted without --critical"
        exit 1
    fi
    [ ! -e "$work/state" ]
    (
        cd "$root/high_pressure/contract_check"
        blood pkg fetch
        blood build hp_contract.main --release -o "$work/verify-contract"
        blood build hp_contract.main --dev -o "$work/verify-contract-dev"
        blood build hp_contract.contract_tests.main --release -o "$work/verify-contract-tests"
    )
fi
for kind in high-pressure critical borm; do
    case "$kind" in
        borm) set -- --with borm ;;
        high-pressure) set -- --profile high-pressure ;;
        critical) set -- --profile high-pressure --critical ;;
    esac
    dest="$work/$kind"
    "$cli" new "$dest" "$@" --db postgres
    if "$cli" new "$dest" "$@"; then exit 1; fi
    cd "$dest"
    blood pkg fetch
    blood check
    blood lint
    if [ "$kind" = critical ]; then
        blood test bloodline_borm
        blood test critical
        # Separate consumer package must not be able to call the coordinator.
        for sym in run_atomic Command ScopedProject grant_allowed fleet_charge record_query; do
            case "$sym" in
                Command|ScopedProject) printf 'namespace hp\npriv fn forbidden(value: critical.%s) {}\n' "$sym" ;;
                *) printf 'namespace hp\npriv fn forbidden() { let _ = critical.%s }\n' "$sym" ;;
            esac >hp/boundary.blood
            if blood check >boundary.log 2>&1; then echo "Critical $sym exposed"; exit 1; fi
            grep -q "unbound_name: critical.$sym" boundary.log || { cat boundary.log; exit 1; }
            rm hp/boundary.blood
        done
        blood check
    else
        test ! -e critical
    fi
    blood test hp
    blood build hp.main --release -o server
    if [ "$mode" = --borm ]; then
        "$cli" openapi >openapi.json
        "$cli" routes >routes.txt
        "$cli" policy check >policy.json
        "$work/verify-contract" "$kind" "$root/high_pressure/critical"
        if [ "$kind" = critical ]; then
            "$work/verify-contract-tests" "$work/verify-contract-dev" "$work/verify-contract" "$root/high_pressure/critical"
        fi
        continue
    fi
    database="example_$(echo "$kind" | tr - _)"
    createdb "$database"
    export BORM_DB_URL="postgresql://$PGUSER:$PGPASSWORD@127.0.0.1:$PGPORT/$database?sslmode=disable"
    (cd "$work/borm-src" && blood pkg fetch)
    "$borm" migrate --directory sql --allow-destructive --json > "$dest/first.json" || { cat "$dest/first.json"; exit 1; }
    "$borm" migrate --directory sql --json > "$dest/repeat.json" || { cat "$dest/repeat.json"; exit 1; }
    grep -q '"count": 0' "$dest/repeat.json"
    echo "Verified migrations for $kind"
    if [ "$kind" = critical ]; then
        path=/projects/i/status
        grants='GRANT USAGE ON SCHEMA hp TO hp_api; GRANT SELECT ON hp.capabilities, hp.enforcement, hp.grants TO hp_api; GRANT UPDATE (lock_token) ON hp.grants TO hp_api; GRANT SELECT, UPDATE ON hp.projects TO hp_api; GRANT SELECT, INSERT ON hp.receipts TO hp_api; GRANT INSERT ON hp.audit, hp.outbox TO hp_api;'
        # Fleet quota is opt-in provisioning, so the durable ledger is only opened to the API role
        # when the profile ships it.
        if [ -f sql/05_quota.sql ]; then
            grants="$grants GRANT SELECT, INSERT, UPDATE ON hp.quota TO hp_api;"
        fi
        psql -Xq -v ON_ERROR_STOP=1 -d "$database" -c "$grants"
    else
        path=/projects/1
        psql -Xq -v ON_ERROR_STOP=1 -d "$database" -c 'GRANT USAGE ON SCHEMA hp TO hp_api; GRANT SELECT ON hp.projects TO hp_api;'
    fi
    export HP_DATABASE_URL="postgresql://hp_app:$PGPASSWORD@127.0.0.1:$PGPORT/$database?sslmode=disable"
    HP_PORT=$(blood run "$root/tests/free_port.blood")
    export HP_PORT
    ./server >server.log 2>&1 &
    pid=$!
    if ! curl -fsS --retry 8 --retry-connrefused --retry-delay 1 --max-time 3 "http://127.0.0.1:${HP_PORT}/health" >health; then
        cat server.log; exit 1
    fi
    kill -0 "$pid"
    test "$(curl -sS -o /dev/null -w '%{http_code}' "http://127.0.0.1:${HP_PORT}$path")" = 403
    stop
    echo "$kind startup, migration replay, health and default denial verified"
done
if [ "$mode" = --borm ]; then
    "$cli" new "$work/state-only" --profile high-pressure --critical --state-only --db postgres
    cd "$work/state-only"
    blood pkg fetch
    blood check
    blood test hp
    "$cli" openapi >openapi.json
    "$cli" routes >routes.txt
    "$cli" policy check >policy.json
    "$work/verify-contract" critical-state "$root/high_pressure/critical"
    echo "state-only critical default denial and state contract verified"
fi
