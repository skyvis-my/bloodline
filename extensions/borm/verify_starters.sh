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
example=$root/examples/critical/setup.sh
"$cli" --dry-run new "$work/dry" --pack critical-service
[ ! -e "$work/dry" ]
if "$cli" new "$work/dry" --with borm --db sqlite; then exit 1; fi
[ ! -e "$work/dry" ]
if [ "$mode" = --borm ]; then
    for removed in "--starter critical" --state-only --with-archive --crud; do
        if "$cli" new "$work/invalid" $removed; then exit 1; fi
        test ! -e "$work/invalid"
    done
    (
        cd "$root/extensions/critical/contract_check"
        blood pkg fetch
        blood build hp_contract.main --release -o "$work/verify-contract"
        blood build hp_contract.main --dev -o "$work/verify-contract-dev"
        blood build hp_contract.contract_tests.main --release -o "$work/verify-contract-tests"
    )
fi
for kind in borm-cache critical borm; do
    dest="$work/$kind"
    if [ "$kind" = critical ]; then
        profile=state
        if [ "$mode" = --borm ]; then profile=archive; fi
        sh "$example" "$dest" "$profile"
        if sh "$example" "$dest"; then exit 1; fi
    else
        set -- --with borm
        if [ "$kind" = borm-cache ]; then set -- "$@" --with-cache; fi
        "$cli" new "$dest" "$@" --db postgres
        if "$cli" new "$dest" "$@"; then exit 1; fi
    fi
    cd "$dest"
    blood pkg fetch
    blood check
    blood lint
    if [ "$kind" = borm-cache ]; then
        cp .bloodline-extensions "$work/cache-owners"
        if "$cli" extensions disable redis-cache > "$work/refusal" 2>&1; then exit 1; fi
        grep -q 'borm-cache starter requires redis-cache' "$work/refusal"
        cmp .bloodline-extensions "$work/cache-owners"
    fi
    if [ "$kind" = critical ]; then
        "$cli" packs list > "$work/packs"
        grep -q '^critical-service: enabled' "$work/packs"
        "$cli" extensions list > "$work/list"
        grep -Fxq 'receipts: disabled' "$work/list"
        grep -Fxq 'weighted-quota: enabled (pack critical-service)' "$work/list"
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
    if [ "$kind" = borm-cache ]; then
        # Cache validation must run even when the pool cannot open.
        if HP_DATABASE_URL=invalid-canary HP_PORT=0 HP_REDIS_URL=redis://127.0.0.1 \
            HP_CACHE_MODE=invalid-canary ./server >invalid.log 2>&1; then exit 1; fi
        for field in HP_DATABASE_URL HP_PORT HP_CACHE_MODE; do
            grep -q "^$field " invalid.log
        done
        if grep -q invalid-canary invalid.log; then exit 1; fi
    fi
    if [ "$mode" = --borm ]; then
        "$cli" openapi >openapi.json
        "$cli" routes >routes.txt
        "$cli" policy check >policy.json
        if [ "$kind" = critical ]; then
            "$cli" critical check >enforcement.json
            cmp enforcement.json "$root/extensions/critical/contract_check/critical.json"
        fi
        "$work/verify-contract" "$kind" "$root/examples/critical/sql"
        if [ "$kind" = critical ]; then
            "$work/verify-contract-tests" "$work/verify-contract-dev" "$work/verify-contract" "$root/examples/critical/sql"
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
        grants='GRANT USAGE ON SCHEMA hp TO hp_api; GRANT SELECT ON hp.capabilities, hp.enforcement, hp.grants TO hp_api; GRANT UPDATE (lock_token) ON hp.grants TO hp_api; GRANT SELECT, UPDATE ON hp.projects TO hp_api; GRANT SELECT, INSERT ON hp.receipts TO hp_api; GRANT INSERT ON hp.audit, hp.outbox TO hp_api; GRANT SELECT, INSERT ON hp.business_claims TO hp_api;'
        if [ -f sql/05_quota.sql ]; then
            grants="$grants GRANT SELECT, INSERT, UPDATE ON hp.quota TO hp_api;"
        fi
        psql -Xq -v ON_ERROR_STOP=1 -d "$database" -c "$grants"
    else
        path=/projects/1
        psql -Xq -v ON_ERROR_STOP=1 -d "$database" -c 'GRANT USAGE ON SCHEMA hp TO hp_api; GRANT SELECT ON hp.projects TO hp_api;'
    fi
    export HP_DATABASE_URL="postgresql://hp_app:$PGPASSWORD@127.0.0.1:$PGPORT/$database?sslmode=disable"
    if [ "$kind" = critical ]; then
        psql -Xq -v ON_ERROR_STOP=1 -d "$database" <<'SQL'
INSERT INTO hp.projects (tenant,id) VALUES ('test','item');
INSERT INTO hp.grants (tenant,subject,resource,permission,enabled)
VALUES ('test','worker','item','project.state.read',true),
       ('test','worker','item','project.state.write',true), ('test','other-worker','item','project.state.write',true);
SQL
        sh "$root/tests/runtime/critical_http.sh" "$root" "$database"
        state=$(psql -XqAt -v ON_ERROR_STOP=1 -d "$database" -c "
            SELECT version, archived,
              (SELECT count(*) FROM hp.receipts WHERE tenant='test'),
              (SELECT count(*) FROM hp.audit WHERE tenant='test'),
              (SELECT count(*) FROM hp.outbox WHERE tenant='test'),
              (SELECT count(*) FROM hp.business_claims WHERE tenant='test')
            FROM hp.projects WHERE tenant='test' AND id='item'")
        [ "$state" = '2|t|1|1|1|1' ] || { echo "Unexpected Critical operation state $state"; exit 1; }
        echo "Verified one mutation, receipt, audit and event across retries"
        sh "$root/tests/runtime/borm_units.sh" "$root" "$work"
    fi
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
    "$cli" new "$work/runtime-only" --with critical
    test -f "$work/runtime-only/critical/postgres.blood"
    test ! -e "$work/runtime-only/sql"
    "$cli" new "$work/api"
    (
        cd "$work/api"
        cp api/main.blood "$work/original-main"
        "$cli" extensions enable critical
        "$cli" extensions list > "$work/list"
        grep -Fxq 'critical: enabled (explicit)' "$work/list"
        for dependency in borm receipts weighted-quota; do
            grep -Fxq "$dependency: disabled" "$work/list"
        done
        test -f critical/package.blood
        test ! -e runtime
        test ! -e sql
        if "$cli" packs enable critical-service > "$work/refusal" 2>&1; then exit 1; fi
        grep -q 'different APIs' "$work/refusal"
        test -f critical/postgres.blood
        blood pkg fetch
        blood check
        cp critical/core.blood "$work/core"
        echo '// local change' >>critical/core.blood
        if "$cli" extensions disable critical > "$work/refusal" 2>&1; then exit 1; fi
        grep -q 'modified critical/core.blood' "$work/refusal"
        mv "$work/core" critical/core.blood
        "$cli" extensions disable critical
        test ! -e critical

        "$cli" extensions enable borm
        "$cli" packs enable critical-service
        "$cli" packs list > "$work/packs"
        grep -q '^critical-service: enabled' "$work/packs"
        "$cli" extensions list > "$work/list"
        grep -Fxq 'borm: enabled (explicit, pack critical-service)' "$work/list"
        grep -Fxq 'receipts: disabled' "$work/list"
        for dependency in critical weighted-quota; do
            grep -Fxq "$dependency: enabled (pack critical-service)" "$work/list"
            if "$cli" extensions disable "$dependency" > "$work/refusal" 2>&1; then exit 1; fi
            grep -q "critical-service requires $dependency" "$work/refusal"
        done
        cmp sql/10_business_operations.sql "$root/extensions/borm/work.sql"
        blood pkg fetch
        blood check
        "$cli" packs disable critical-service
        "$cli" packs list > "$work/packs"
        grep -q '^critical-service: disabled' "$work/packs"
        "$cli" extensions list > "$work/list"
        grep -Fxq 'borm: enabled (explicit)' "$work/list"
        test ! -e critical
        cmp sql/10_business_operations.sql "$root/extensions/borm/work.sql"
        "$cli" extensions disable borm
        cmp api/main.blood "$work/original-main"
        cmp workspace.blood "$root/tools/skills/bloodline/assets/starter/workspace.blood"
        cmp api/package.blood "$root/tools/skills/bloodline/assets/starter/api/package.blood"
        cmp package.lock "$root/tools/skills/bloodline/assets/starter/package.lock"
        cmp sql/10_business_operations.sql "$root/extensions/borm/work.sql"
    )
    "$cli" new "$work/shared-sql" --starter rest --with auth --pack critical-service
    (
        cd "$work/shared-sql"
        diff -r "$root/extensions/auth/sql" sql
        echo "application migration" >sql/01_commands.sql
        "$cli" packs disable critical-service
        grep -Fxq "application migration" sql/01_commands.sql
        "$cli" packs enable critical-service
        grep -Fxq "application migration" sql/01_commands.sql
        cmp sql/001.sql "$root/extensions/auth/sql/001.sql"
    )
    for profile in critical-state critical-crud; do
        if [ "$profile" = critical-state ]; then
            sh "$example" "$work/$profile"
        else
            sh "$example" "$work/$profile" crud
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
        "$work/verify-contract" "$profile" "$root/examples/critical/sql"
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
