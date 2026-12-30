#!/bin/sh
set -eu
cd "$(dirname "$0")"
export PATH="${PG_BIN:-$(pg_config --bindir)}:$PATH"
prototype=false
verify_contracts=false
models=false
ledger_enabled=${MARKET_LEDGER:-false}
case "$ledger_enabled" in true|false) ;; *) echo 'MARKET_LEDGER must be true or false' >&2; exit 2 ;; esac
# Keep the former broad admin and worker suites available explicitly.
case ${1:-verify} in
    legacy) shift ;;
    migration) shift; exec sh native/migration/verify.sh "$@" ;;
    preflight|compiler|serve|verify|models|blood) set -- native "$@" ;;
esac
if [ "${1:-}" = native ]; then
    shift
    case "${1:-verify}" in
        preflight) exec blood run checks/coverage.blood -- --preflight ;;
        verify) verify_contracts=true; set -- prototype trial ;;
        models|serve|blood|compiler) set -- prototype "$@" ;;
        *) echo 'Usage: sh run.sh native [preflight|compiler|verify|models|serve|blood COMMAND...]' >&2; exit 2 ;;
    esac
fi
if [ "${1:-}" = prototype ]; then
    shift
    if [ "$#" -eq 0 ]; then
        sh run.sh trial
        exec sh run.sh prototype trial
    fi
    prototype=true
    case "$1" in
        models)
            models=true
            case "$#:${2:-}" in
                1:) set -- trial ;;
                2:serve) set -- serve ;;
                *) echo 'Usage: sh run.sh prototype models [serve]' >&2; exit 2 ;;
            esac ;;
        verify) set -- trial ;;
        trial|serve|blood|compiler) ;;
        *) echo 'Usage: sh run.sh prototype [models|trial|serve|verify|compiler|blood COMMAND...]' >&2; exit 2 ;;
    esac
fi
if [ "${1:-}" = confirmed ]; then
    set -- parity
    while IFS= read -r suite; do
        set -- "$@" "$suite"
    done < upstream/confirmed.txt
    [ "$#" -gt 1 ] || exit 1
fi
# Only the serving worker receives provider configuration. Tests start with
# all integrations disabled, even in a shell configured for live delivery.
email_kind=${MARKET_EMAIL_PROVIDER_KIND-generic}
email_from=${MARKET_EMAIL_FROM-}
payment_kind=${MARKET_PAYMENT_PROVIDER_KIND-generic}
unset MARKET_EMAIL_PROVIDER_KIND MARKET_EMAIL_FROM MARKET_PAYMENT_PROVIDER_KIND
email_url=${MARKET_EMAIL_PROVIDER_URL-}
email_token=${MARKET_EMAIL_PROVIDER_TOKEN-}
webhook_url=${MARKET_WEBHOOK_PROVIDER_URL-}
webhook_token=${MARKET_WEBHOOK_PROVIDER_TOKEN-}
payment_url=${MARKET_PAYMENT_PROVIDER_URL-}
payment_token=${MARKET_PAYMENT_PROVIDER_TOKEN-}
provider_test=${MARKET_PROVIDER_TEST-false}
unset MARKET_EMAIL_PROVIDER_URL MARKET_EMAIL_PROVIDER_TOKEN MARKET_WEBHOOK_PROVIDER_URL MARKET_WEBHOOK_PROVIDER_TOKEN
unset MARKET_PAYMENT_PROVIDER_URL MARKET_PAYMENT_PROVIDER_TOKEN MARKET_PROVIDER_TEST
shop_port=${SHOP_PORT:-18660}
db_port=${PGPORT:-18661}
check_port() {
    case "$2" in '' | 0 | 0[0-9]* | *[!0-9]* | ???????*) echo "$1 must be a port from 1 to 65535" >&2; exit 2 ;; esac
    if [ "$2" -gt 65535 ]; then echo "$1 must be a port from 1 to 65535" >&2; exit 2; fi
}
check_port SHOP_PORT "$shop_port"
check_port PGPORT "$db_port"
if [ "$prototype" = true ] && [ "$1" != blood ]; then
    blood run checks/coverage.blood -- --preflight
    blood run checks/medusa_parity.blood
fi
case ${1:-verify} in
    verify|boundary|trial)
        blood run checks/boundary.blood
        if [ "${1:-verify}" = boundary ]; then exit 0; fi ;;
esac
shop_base="http://127.0.0.1:$shop_port"
unset PGHOSTADDR PGSERVICE
pid=
worker_pid=
mock_pid=
medusa=
export PGHOST=127.0.0.1 PGPORT="$db_port" PGUSER=postgres PGDATABASE=postgres
work=$(mktemp -d /tmp/commerce.XXXXXXXX)
cleanup() {
    if [ -n "$mock_pid" ]; then kill "$mock_pid" 2>/dev/null || true; wait "$mock_pid" 2>/dev/null || true; fi
    if [ -n "$worker_pid" ]; then kill "$worker_pid" 2>/dev/null || true; wait "$worker_pid" 2>/dev/null || true; fi
    if [ -n "${medusa:-}" ]; then kill "$medusa" 2>/dev/null || true; wait "$medusa" 2>/dev/null || true; fi
    if [ -n "${pid:-}" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
    if [ -f "$work/db/postmaster.pid" ]; then pg_ctl -D "$work/db" -m fast -w stop; fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
build="$work/build"
mkdir -p "$build"
cp workspace.blood.in "$build/workspace.blood"
cp -R ../../bloodline "$build/"
cp -R package.lock admin storefront "$build/"
blood run checks/mount.blood -- "$build/admin/operations.blood"
if [ "$prototype" = true ]; then
    cp native/worker/*.blood native/workflow/recover*.blood native/providers/*.blood native/payments/*.blood "$build/storefront/"
    cp native/storage.blood native/admin_bridge.blood "$build/admin/"
    cp -R prototype/trade "$build/"
    sed 's/"admin", "storefront"/"trade", "admin", "storefront"/' workspace.blood.in > "$build/workspace.blood"
    sed '/^    deps: \[/a\
        Dep { name: "trade" }
' admin/package.blood > "$build/admin/package.blood"
fi
if [ "${1:-}" = trial ]; then
    cp -R prototype/checks "$build/storefront/trials"
    if [ "$prototype" = true ]; then
        sed 's/^priv const TRACE_ROUTES: bool = false/priv const TRACE_ROUTES: bool = true/' admin/server.blood > "$build/admin/server.blood"
        cp native/providers/checks/*mock.blood "$build/storefront/"
        cp native/http/*.blood "$build/storefront/trials/"
        for suite in native/admin/*; do
            for source in "$suite"/*.blood; do
                [ -f "$source" ] || continue
                cp "$source" "$build/storefront/trials/${suite##*/}_${source##*/}"
            done
        done
    fi
fi
sed "s|^pub const SHOP_PORT: u16 = 18660|pub const SHOP_PORT: u16 = $shop_port|" storefront/main.blood > "$build/storefront/main.blood"
grep -qx "pub const SHOP_PORT: u16 = $shop_port" "$build/storefront/main.blood" || { echo 'SHOP_PORT did not reach the staged storefront' >&2; exit 1; }
framework=$(cd ../.. && pwd)
install_extensions() (
    cd "$build"
    BLOODLINE_ROOT="$framework" blood run "$framework/tools/skills/bloodline/scripts/extensions.blood" -- "$@"
)
install_extensions vendor critical
commerce_blood() (cd "$build" && blood "$@")
commerce_blood pkg fetch
if [ "${1:-}" = compiler ] || [ "$verify_contracts" = true ]; then
    blood run checks/compiler.blood -- "$build"
    if [ "${1:-}" = compiler ]; then exit 0; fi
fi
if [ "${1:-}" = metrics ]; then
    install_extensions enable instrumentation
    cp checks/metrics_tests.blood "$build/admin/"
    commerce_blood test admin/metrics_tests.blood
    exit
fi
if [ "${1:-}" = blood ]; then
    shift
    commerce_blood "$@"
    exit
fi
entry=storefront.main
if [ "${1:-verify}" = compare ]; then entry=storefront.benchmark.main; fi
commerce_blood build "$entry" --release -o "$work/server"
export PGPASSWORD=$(openssl rand -hex 24)
echo "$PGPASSWORD" > "$work/pass"
initdb -D "$work/db" -U postgres -A scram-sha-256 --pwfile="$work/pass" >/dev/null
pg_ctl -D "$work/db" -o "-h 127.0.0.1 -p $PGPORT -k $work" -l "$work/log" -w start || { tail -20 "$work/log" >&2; exit 1; }
password=$(openssl rand -hex 24)
psql -Xq -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE shop LOGIN PASSWORD '$password';
SQL
if [ "$prototype" = true ]; then
    psql -Xq -1 -v ON_ERROR_STOP=1 -f prototype/medusa/schema.sql
    # Compare before private functions introduce dependencies on public row types.
    if [ "$models" = true ] && [ "$1" = trial ]; then . ./prototype/medusa/reference.sh; fi
    worker_password=$(openssl rand -hex 24)
    psql -Xq -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE shop_worker LOGIN PASSWORD '$worker_password';
SQL
    worker_url="postgresql://shop_worker:$worker_password@127.0.0.1:$PGPORT/postgres?sslmode=disable"
    for ddl in native/sql/*.sql native/admin/*/*.sql native/seed.sql native/grants.sql native/worker/*.sql native/payments/*.sql native/workflow/store.sql native/workflow/compensate.sql; do
        psql -Xq -v ON_ERROR_STOP=1 -f "$ddl"
    done
    if [ "$ledger_enabled" = true ]; then
        psql -Xq -1 -v ON_ERROR_STOP=1 -f ../../extensions/ledger/ledger.sql
        psql -Xq -v ON_ERROR_STOP=1 -f native/ledger/install.sql
    fi
else
    for migration in admin/migrations/*/*.sql storefront/sql/seed.sql; do
        # The Medusa profile alone has public.sales_channel and public.cart.
        [ "$migration" != admin/migrations/99/99_parity_lanes.sql ] || continue
        psql -Xq -v ON_ERROR_STOP=1 -f "$migration"
    done
    psql -Xq -v ON_ERROR_STOP=1 -f storefront/sql/runtime_grants.sql
fi
# Start the worker only after configuration validation. Keep the database
# owner's password and unrelated credentials out of the worker process.
serving_worker() {
    unset PGPASSWORD
    export MARKET_WORKER_URL="$worker_url" MARKET_WORKER_PHASE="$1" MARKET_PROVIDER_TEST="$provider_test"
    export MARKET_EMAIL_PROVIDER_KIND="$email_kind" MARKET_PAYMENT_PROVIDER_KIND="$payment_kind"
    if [ -n "$email_from" ]; then export MARKET_EMAIL_FROM="$email_from"; fi
    if [ -n "$email_url$email_token" ]; then
        export MARKET_EMAIL_PROVIDER_URL="$email_url" MARKET_EMAIL_PROVIDER_TOKEN="$email_token"
    fi
    if [ -n "$webhook_url$webhook_token" ]; then
        export MARKET_WEBHOOK_PROVIDER_URL="$webhook_url" MARKET_WEBHOOK_PROVIDER_TOKEN="$webhook_token"
    fi
    if [ -n "$payment_url$payment_token" ]; then
        export MARKET_PAYMENT_PROVIDER_URL="$payment_url" MARKET_PAYMENT_PROVIDER_TOKEN="$payment_token"
    fi
    exec "$work/worker"
}
if [ "$prototype" = true ] && [ "${1:-}" = serve ]; then
    commerce_blood build storefront.worker.main --release -o "$work/worker"
    (serving_worker validate)
    if [ -n "$payment_url" ]; then
        psql -Xq -v ON_ERROR_STOP=1 -v adapter="$payment_kind" <<'SQL'
SELECT provider_payment.enable(:'adapter');
SQL
    fi
fi
if curl -s --max-time 2 -o /dev/null "$shop_base/"; then echo "SHOP_PORT $shop_port already has an HTTP listener" >&2; exit 1; fi
server_out=/dev/null
if [ "$prototype" = true ] && [ "${1:-}" = trial ]; then server_out="$work/operations"; fi
PGPASSWORD= MARKET_URL="postgresql://shop:$password@127.0.0.1:$PGPORT/postgres?sslmode=disable" "$work/server" >"$server_out" &
pid=$!
curl -fs --retry 6 --retry-connrefused --retry-delay 1 --max-time 3 -H 'Authorization: Bearer alice' "$shop_base/store/products" >/dev/null
kill -0 "$pid"
case ${1:-verify} in
    trial)
        echo "Commerce lifecycle trial (native=$prototype)"
        if [ "$prototype" = true ]; then
            for proof in native/workflow/checks/*.sql; do
                psql -Xq -v ON_ERROR_STOP=1 -f "$proof"
            done
            psql -Xq -v ON_ERROR_STOP=1 -f native/fault.sql
            commerce_blood run storefront.trial.main --release
            psql -Xq -v ON_ERROR_STOP=1 -c 'DROP TRIGGER checkout_fault ON public.notification; DROP TRIGGER capture_fault ON public.capture;'
            . ./native/workflow/restart.sh
            for proof in prototype/medusa/checks/structure.sql prototype/medusa/checks/permissions.sql native/checks/*.sql; do
                psql -Xq -v ON_ERROR_STOP=1 -f "$proof"
            done
            if [ "$models" = true ]; then . ./prototype/medusa/read.sh; fi
            psql -Xq -v ON_ERROR_STOP=1 -f native/admin/ops/checks/fixtures.sql
            commerce_blood run storefront.aftersales.main --release
            psql -Xq -v ON_ERROR_STOP=1 -f native/admin/pricing/checks/combined.sql
            blood run checks/coverage.blood -- "$work/operations"
            commerce_blood build storefront.worker.main --release -o "$work/worker"
            psql -Xq -v ON_ERROR_STOP=1 -f native/worker/checks/leases.sql
            psql -Xq -v ON_ERROR_STOP=1 -f native/worker/checks/setup.sql
            PGPASSWORD= MARKET_WORKER_URL="$worker_url" MARKET_WORKER_PHASE=publish "$work/worker"
            psql -Xq -v ON_ERROR_STOP=1 -f native/worker/checks/expire.sql
            PGPASSWORD= MARKET_WORKER_URL="$worker_url" MARKET_WORKER_PHASE=recover "$work/worker"
            psql -Xq -v ON_ERROR_STOP=1 -f native/worker/checks/verify.sql
            echo 'Verified native admin API, worker delivery and recovery'
            . ./native/providers/checks/run.sh
            if [ "$ledger_enabled" = true ]; then
                psql -Xq -v ON_ERROR_STOP=1 -f native/ledger/verify.sql
            fi
            . ./native/workflow/operator.sh
        else
            psql -Xq -v ON_ERROR_STOP=1 -f prototype/sql/fault.sql
            psql -Xq -v ON_ERROR_STOP=1 -f prototype/sql/payment_fault.sql
            commerce_blood run storefront.trial.main --release
            for proof in stock ledger snapshot; do
                psql -Xq -v ON_ERROR_STOP=1 -v strict=false -f "prototype/sql/$proof.sql"
            done
        fi
        echo "Verified inventory, checkout, capture, refund and fulfillment (native=$prototype)" ;;
    serve)
        if [ "$prototype" = true ]; then
            serving_worker run &
            worker_pid=$!
        fi
        echo "Shop listening on $shop_base"
        if [ -n "$worker_pid" ]; then
            while kill -0 "$pid" 2>/dev/null && kill -0 "$worker_pid" 2>/dev/null; do sleep 1; done
            echo 'The native server or worker exited unexpectedly' >&2
            exit 1
        fi
        wait "$pid" ;;
    verify)
        psql -Xq -v ON_ERROR_STOP=1 -f storefront/sql/admin_seed.sql
        psql -Xq -v ON_ERROR_STOP=1 -f storefront/sql/compensate.sql
        commerce_blood build storefront.verify.main --release -o "$work/verify"
        MARKET_VERIFY_PHASE=base "$work/verify"
        psql -Xq -v ON_ERROR_STOP=1 -f storefront/sql/evidence.sql
        psql -Xq -v ON_ERROR_STOP=1 -f storefront/sql/option_counts.sql
        MARKET_VERIFY_PHASE=extensions "$work/verify"
        psql -Xq -v ON_ERROR_STOP=1 -f storefront/sql/extension_evidence.sql
        worker_password=$(openssl rand -hex 24)
        psql -Xq -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE shop_worker LOGIN PASSWORD '$worker_password';
SQL
        psql -Xq -v ON_ERROR_STOP=1 -f storefront/sql/tasks.sql
        MARKET_CHECK_URL="postgresql://shop:$password@127.0.0.1:$PGPORT/postgres?sslmode=disable" commerce_blood run storefront.qualification.main --release
        commerce_blood build storefront.worker.main --release -o "$work/worker"
        export MARKET_WORKER_URL="postgresql://shop_worker:$worker_password@127.0.0.1:$PGPORT/postgres?sslmode=disable"
        MARKET_WORKER_PHASE=publish "$work/worker"
        psql -Xq -v ON_ERROR_STOP=1 -f storefront/sql/restart.sql
        MARKET_WORKER_PHASE=recover "$work/worker"
        psql -Xq -v ON_ERROR_STOP=1 -f storefront/sql/delivered.sql ;;
    upstream|parity|collections|buyget|variant-reads|tier-reads|group-membership|customer-profile|store-addresses|payment-sessions|pending-checkout|session-switch|locations|providers|currencies|region-admin|region-reads)
        . ./upstream/run.sh ;;
    compare)
        base=$shop_base
        cd ../../extensions/borm/commerce
        export BLOOD_STORE_PROFILE=market
        . ./compare.sh
        psql -Xq -v ON_ERROR_STOP=1 -f ../../../examples/commerce/storefront/sql/benchmark.sql ;;
    *) echo 'Usage: sh run.sh [preflight|verify|models|migration|native|legacy|prototype|blood COMMAND...|metrics|serve|verify|boundary|upstream|confirmed|parity|collections|buyget|variant-reads|tier-reads|group-membership|customer-profile|store-addresses|payment-sessions|pending-checkout|session-switch|locations|providers|currencies|region-admin|region-reads|compare]' >&2; exit 2 ;;
esac
