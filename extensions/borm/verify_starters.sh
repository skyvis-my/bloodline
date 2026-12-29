#!/bin/sh
set -eu
work=$1
mode=${2:-}
root=$(cd ../.. && pwd)
cli=$root/bloodline-cli
borm=${HP_BORM_CLI:-}
pid=
stop() {
    if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; pid=; fi
}
trap stop EXIT
trap 'exit 1' INT TERM
"$cli" --dry-run new "$work/dry" --with critical
[ ! -e "$work/dry" ]
if "$cli" new "$work/dry" --with borm --db sqlite; then exit 1; fi
[ ! -e "$work/dry" ]
if [ "$mode" = --borm ]; then
    if "$cli" new "$work/state" --with borm --state-only; then
        echo "State-only accepted without --with critical"
        exit 1
    fi
    [ ! -e "$work/state" ]
    if "$cli" new "$work/invalid" --with critical --crud --state-only; then exit 1; fi
    for other in --state-only --crud; do
        if "$cli" new "$work/invalid" --with critical --with-archive "$other"; then exit 1; fi
    done
    [ ! -e "$work/invalid" ]
    (
        cd "$root/extensions/critical/contract_check"
        blood pkg fetch
        blood build hp_contract.main --release -o "$work/verify-contract"
        blood build hp_contract.main --dev -o "$work/verify-contract-dev"
        blood build hp_contract.contract_tests.main --release -o "$work/verify-contract-tests"
    )
fi
for kind in borm-cache critical borm; do
    case "$kind" in
        borm) set -- --with borm ;;
        borm-cache) set -- --with borm --with-cache ;;
        critical)
            set -- --with critical
            if [ "$mode" = --borm ]; then set -- "$@" --with-archive; fi ;;
    esac
    dest="$work/$kind"
    "$cli" new "$dest" "$@" --db postgres
    if "$cli" new "$dest" "$@"; then exit 1; fi
    cd "$dest"
    blood pkg fetch
    blood check
    blood lint
    if [ "$kind" = critical ]; then
        test ! -e critical/postgres.blood
        test ! -e critical/resource.blood
        test ! -e critical/resource_tests.blood
        blood test bloodline_borm
        blood test critical
        for sym in run_atomic Command ScopedProject grant_allowed fleet_charge record_query insert_project delete_project lookup_query; do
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
        if [ "$kind" = critical ]; then
            "$cli" critical check >enforcement.json
            cmp enforcement.json "$root/extensions/critical/contract_check/critical.json"
        fi
        "$work/verify-contract" "$kind" "$root/extensions/critical/migrations"
        if [ "$kind" = critical ]; then
            "$work/verify-contract-tests" "$work/verify-contract-dev" "$work/verify-contract" "$root/extensions/critical/migrations"
        fi
        continue
    fi
    database="example_$(echo "$kind" | tr - _)"
    createdb "$database"
    export BORM_DB_URL="postgresql://$PGUSER:$PGPASSWORD@127.0.0.1:$PGPORT/$database?sslmode=disable"
    test ! -e "$dest/transactions" && test ! -e "$dest/adapters" || exit 1
    "$borm" migrate --directory sql --allow-destructive --json > "$dest/first.json" || { cat "$dest/first.json"; exit 1; }
    "$borm" migrate --directory sql --json > "$dest/repeat.json" || { cat "$dest/repeat.json"; exit 1; }
    grep -q '"count": 0' "$dest/repeat.json"
    echo "Verified migrations for $kind"
    if [ "$kind" = critical ]; then
        path=/projects/i/state/status
        grants='GRANT USAGE ON SCHEMA hp TO hp_api; GRANT SELECT ON hp.capabilities, hp.enforcement, hp.grants TO hp_api; GRANT UPDATE (lock_token) ON hp.grants TO hp_api; GRANT SELECT, UPDATE ON hp.projects TO hp_api; GRANT SELECT, INSERT ON hp.receipts TO hp_api; GRANT INSERT ON hp.audit, hp.outbox TO hp_api;'
        if [ -f sql/05_quota.sql ]; then
            grants="$grants GRANT SELECT, INSERT, UPDATE ON hp.quota TO hp_api;"
        fi
        psql -Xq -v ON_ERROR_STOP=1 -d "$database" -c "$grants"
    else
        path=/projects/1
        psql -Xq -v ON_ERROR_STOP=1 -d "$database" -c 'GRANT USAGE ON SCHEMA hp TO hp_api; GRANT SELECT ON hp.projects TO hp_api;'
    fi
    export HP_DATABASE_URL="postgresql://hp_app:$PGPASSWORD@127.0.0.1:$PGPORT/$database?sslmode=disable"
    HP_PORT=$(blood run "$root/tests/runtime/free_port.blood")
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
    "$cli" new "$work/api"
    (
        cd "$work/api"
        cp api/main.blood "$work/original-main"
        "$cli" extensions enable borm
        "$cli" extensions enable critical
        "$cli" extensions list > "$work/list"
        for dependency in borm receipts weighted-quota; do
            grep -q "^$dependency: enabled" "$work/list"
            if "$cli" extensions disable "$dependency" > "$work/refusal" 2>&1; then exit 1; fi
            grep -q "critical requires $dependency" "$work/refusal"
        done
        blood pkg fetch
        blood check
        cp critical/core.blood "$work/core"
        echo '// local change' >>critical/core.blood
        if "$cli" extensions disable critical > "$work/refusal" 2>&1; then exit 1; fi
        grep -q 'modified critical/core.blood' "$work/refusal"
        mv "$work/core" critical/core.blood
        "$cli" extensions disable critical borm receipts weighted-quota
        cmp api/main.blood "$work/original-main"
        cmp workspace.blood "$root/tools/skills/bloodline/assets/starter/workspace.blood"
        cmp api/package.blood "$root/tools/skills/bloodline/assets/starter/api/package.blood"
        cmp package.lock "$root/package.lock"
        test ! -e sql
    )
    "$cli" new "$work/explicit-state" --with critical --state-only
    for profile in critical-state critical-crud; do
        case "$profile" in
            critical-state) set -- ;;
            critical-crud) set -- --crud ;;
        esac
        "$cli" new "$work/$profile" --with critical "$@" --db postgres
        if [ "$profile" = critical-state ]; then
            cmp "$work/explicit-state/hp/main.blood" "$work/$profile/hp/main.blood"
        fi
        cd "$work/$profile"
        if grep -nE 'project\.(archive|restore)|archiveProject|restoreProject|ProjectCommand\.Archive|^//%' critical/*.blood hp/*.blood; then exit 1; fi
        if [ "$profile" = critical-state ]; then
            if grep -nE 'ResourcePolicy|ProjectView|createProject|deleteProject|readProject|project\.(create|delete|read)|insert_project|delete_project|lookup_query' critical/*.blood hp/*.blood; then exit 1; fi
        fi
        blood pkg fetch
        blood test critical
        blood check
        blood test hp
        "$cli" openapi >openapi.json
        "$cli" routes >routes.txt
        "$cli" policy check >policy.json
        "$cli" critical check >enforcement.json
        cmp enforcement.json "$root/extensions/critical/contract_check/$profile.json"
        "$work/verify-contract" "$profile" "$root/extensions/critical/migrations"
    done
    blood build hp.main --release -o server
    if HP_QUOTA_MODE=private-sentinel "$cli" critical check >invalid.json; then exit 1; fi
    grep -q '"ok":false' invalid.json
    grep -q 'C38.quota' invalid.json
    if grep -q 'private-sentinel' invalid.json; then exit 1; fi
    if HP_DATABASE_URL= HP_REQUEST_TIMEOUT_MS=250 HP_POOL_WAIT_MS=250 ./server >refusal.log 2>&1; then exit 1; fi
    grep -q 'C38.deadline' refusal.log
    cp "$root/extensions/critical/contract_check/devices_tests.in" critical/devices_tests.blood
    sed -e 's/MODEL_NAME: str = "projects"/MODEL_NAME: str = "devices"/' -e 's/"archived"/"enabled"/' \
        -e 's/REQUIRE_PARENT: bool = false/REQUIRE_PARENT: bool = true/' \
        -e 's/LOCK_WRITES: bool = false/LOCK_WRITES: bool = true/' critical/model.blood >device-model
    mv device-model critical/model.blood
    blood test critical -k 'alternate model'
    blood test hp
    "$cli" critical check >devices.json
    "$cli" openapi >device-api.json
    "$cli" routes >device-routes
    grep -Fq 'devices.state.write' devices.json
    grep -q '"parent_required":true' devices.json
    grep -q '"lock_writes":true' devices.json
    grep -q '/devices/' device-routes
    grep -q '"enabled"' device-api.json
    if grep -E 'archived|/projects/|Project|project[.]' devices.json device-api.json device-routes; then exit 1; fi
    sed 's/"enabled"/"deleted"/' critical/model.blood >bad-model
    mv bad-model critical/model.blood
    if "$cli" critical check >invalid-model.json; then exit 1; fi
    grep -q 'C41.model' invalid-model.json
fi
