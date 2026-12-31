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
    preflight|compiler|serve|verify|contracts|models|openapi|metrics|blood) set -- native "$@" ;;
esac
if [ "${1:-}" = native ]; then
    shift
    # Medusa resets the database between spec files. These fixtures reuse
    # fixed currencies, tags and product handles, including after failed imports.
    if [ "$#" = 2 ] && [ "$1" = contracts ] && { [ "$2" = catalog-admin ] || [ "$2" = catalog-store ] || [ "$2" = carts-store ] || [ "$2" = promotions-store ] || [ "$2" = medusa-contracts ]; }; then
        failed=0
        for file in upstream/native/"$2"/*.test.mjs; do
            suite=${file##*/}
            sh run.sh native contracts "$2" "${suite%.test.mjs}" || failed=1
        done
        exit "$failed"
    fi
    case "${1:-verify}" in
        preflight)
            blood run schema/critical_replay.blood
            blood run checks/retention_profiles.blood
            exec blood run checks/coverage.blood -- --preflight ;;
        verify) verify_contracts=true; set -- prototype trial ;;
        contracts|models|openapi|metrics|serve|blood|compiler) set -- prototype "$@" ;;
        *) echo 'Usage: sh run.sh native [preflight|compiler|verify|contracts|models|openapi|metrics|serve|blood COMMAND...]' >&2; exit 2 ;;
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
        verify) verify_contracts=true; set -- trial ;;
        trial|contracts|openapi|metrics|serve|blood|compiler) ;;
        *) echo 'Usage: sh run.sh prototype [models|contracts|openapi|metrics|trial|serve|verify|compiler|blood COMMAND...]' >&2; exit 2 ;;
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
if [ "${1:-}" = openapi ]; then exec 3>&1; exec 1>&2; fi
shop_port=${SHOP_PORT:-18660}
db_port=${PGPORT:-18661}
check_port() {
    case "$2" in '' | 0 | 0[0-9]* | *[!0-9]* | ???????*) echo "$1 must be a port from 1 to 65535" >&2; exit 2 ;; esac
    if [ "$2" -gt 65535 ]; then echo "$1 must be a port from 1 to 65535" >&2; exit 2; fi
}
check_port SHOP_PORT "$shop_port"
check_port PGPORT "$db_port"
if [ "$prototype" = true ] && [ "$1" != blood ]; then
    blood run schema/critical_replay.blood
    blood run checks/retention_profiles.blood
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
export PGHOST=127.0.0.1 PGPORT="$db_port" PGUSER=postgres PGDATABASE=postgres
work=$(mktemp -d /tmp/commerce.XXXXXXXX)
cleanup() {
    if [ -n "$mock_pid" ]; then kill "$mock_pid" 2>/dev/null || true; wait "$mock_pid" 2>/dev/null || true; fi
    if [ -n "$worker_pid" ]; then kill "$worker_pid" 2>/dev/null || true; wait "$worker_pid" 2>/dev/null || true; fi
    if [ -n "${medusa:-}" ]; then kill "$medusa" 2>/dev/null || true; wait "$medusa" 2>/dev/null || true; fi
    if [ -n "${pid:-}" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
    if [ -f "$work/db/postmaster.pid" ]; then
        pg_ctl -D "$work/db" -m fast -w stop ||
            pg_ctl -D "$work/db" -m immediate -w stop || {
                echo "Could not confirm PostgreSQL shutdown. Retained $work" >&2
                return 1
            }
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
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
        cp checks/guard_inventory.blood "$build/admin/"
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
if [ "${1:-}" = openapi ] || [ "$verify_contracts" = true ]; then
    cp checks/fields.json "$build/"
    cp checks/openapi.blood "$build/admin/"
    if [ "$1" = openapi ]; then
        cp checks/openapi_main.blood "$build/storefront/"
        commerce_blood build storefront.openapi.main --release -o "$work/exporter"
        (cd "$build" && "$work/exporter") >&3
        exit
    fi
    commerce_blood test admin/openapi.blood
fi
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
    . ./native/install.sh
    # The upstream location suite creates its entire warehouse registry through HTTP.
    if [ "$1" = contracts ] && [ "${2:-}" = locations-admin ]; then
        install_commerce_schema "$PGDATABASE"
        psql -Xq -v ON_ERROR_STOP=1 -c "INSERT INTO public.fulfillment_provider (id) VALUES ('manual_test-provider')"
    else
        install_commerce_schema "$PGDATABASE" native/seed.sql
        # The Medusa shipping-option and order suites attach manual_test-provider, which the
        # reference lane provisions through MARKET_SHIPPING_SUITE. Keep it scoped to
        # these suites so the other medusa-contracts runs see the same clean registry.
        # store-shipping-calculated needs both, because its fixture attaches the calculated
        # provider to a stock location before it files any shipping option.
        if [ "$1" = contracts ] && { [ "${2:-}" = shipping ] ||
            { [ "${2:-}" = medusa-contracts ] && { [ "${3:-}" = shipping-option ] ||
                [ "${3:-}" = order ] || [ "${3:-}" = store-shipping-calculated ]; }; }; }; then
            psql -Xq -v ON_ERROR_STOP=1 -c "INSERT INTO public.fulfillment_provider (id)
                VALUES ('manual_test-provider'), ('manual-calculated_test-provider-calculated')
                ON CONFLICT (id) DO NOTHING"
        fi
        # store-cart-tax-data registers its provider module options as a role default,
        # before the server starts, so the store role reads them at login.
        if [ "$1" = contracts ] && [ "${2:-}" = medusa-contracts ] && [ "${3:-}" = store-cart-tax-data ]; then
            psql -Xq -v ON_ERROR_STOP=1 -f upstream/parity/store-cart-tax-data/provider.sql
        fi
    fi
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
server_out=${MARKET_SERVER_LOG:-/dev/null}
if [ "${1:-}" = serve ] && [ "${MARKET_TELEMETRY:-off}" = otlp ]; then server_out=/dev/stdout; fi
if [ "$prototype" = true ] && [ "${1:-}" = trial ]; then server_out="$work/operations"; fi
PGPASSWORD= MARKET_URL="postgresql://shop:$password@127.0.0.1:$PGPORT/postgres?sslmode=disable" "$work/server" >>"$server_out" &
pid=$!
curl -fs --retry 6 --retry-connrefused --retry-delay 1 --max-time 3 -H 'Authorization: Bearer alice' "$shop_base/store/products" >/dev/null
kill -0 "$pid"
case ${1:-verify} in
    contracts)
        # A named group starts from the same clean database as the top-level tests.
        group=${2:-}
        case "$group" in *[!a-z0-9-]*) echo 'Invalid contract group' >&2; exit 2 ;; esac
        suite=${3:-}
        case "$suite" in *[!a-z0-9-]*) echo 'Invalid contract suite' >&2; exit 2 ;; esac
        if [ "$#" -gt 3 ] || [ ! -d "upstream/native/$group" ]; then
            echo 'Usage: sh run.sh native contracts [group [suite]]' >&2
            exit 2
        fi
        if [ "$group" = catalog-admin ] && { [ "$suite" = product-export ] || [ "$suite" = product-import-roundtrip ]; }; then
            notice_title='Product export'
            if [ "$suite" = product-import-roundtrip ]; then notice_title='Product import'; fi
            export_password=$(openssl rand -hex 24)
            psql -Xq -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE catalog_fixture LOGIN PASSWORD '$export_password';
CREATE VIEW public.catalog_fixture_notices AS
    SELECT id FROM public.notification WHERE resource_id = 'demo'
        AND resource_type = 'shop.admin.notification' AND channel = 'feed'
        AND data->>'title' = '$notice_title';
GRANT DELETE ON public.catalog_fixture_notices TO catalog_fixture;
SQL
        fi
        if [ "$group" = inventory-admin ] && { [ -z "$suite" ] || [ "$suite" = export ]; }; then
            # Only this temporary cluster exposes the fixture reset. Keep the database owner
            # and the shop login out of the test process.
            reset_password=$(openssl rand -hex 24)
            psql -Xq -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE inventory_fixture LOGIN PASSWORD '$reset_password';
CREATE VIEW public.inventory_export_notices AS
    SELECT id FROM public.notification WHERE resource_id = 'demo'
        AND resource_type = 'shop.admin.notification' AND channel = 'feed'
        AND data->>'title' = 'Inventory export';
GRANT DELETE ON public.inventory_export_notices TO inventory_fixture;
SQL
        fi
        # The transfer contracts read the guest approval token from mail, so they need this
        # restricted view and nothing wider. Keep it scoped to the suites that read it so the
        # other contract runs see the same clean registry.
        if [ "$group" = account ] || { [ "$group" = medusa-contracts ] && [ "$suite" = transfer-flow ]; }; then
            mailbox_password=$(openssl rand -hex 24)
            psql -Xq -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE transfer_fixture LOGIN PASSWORD '$mailbox_password';
CREATE VIEW public.transfer_test_mail AS
    SELECT n.resource_id AS order_id, n.data->>'token' AS token
    FROM public.notification n JOIN public."order" o ON o.id = n.resource_id
    JOIN critical.notification_delivery d ON d.notice_id = n.id AND d.channel = 'email'
    WHERE n.channel = 'email' AND n.trigger_type = 'order.transfer_requested'
      AND n."to" = 'tony@stark-industries.com' AND n.deleted_at IS NULL
      AND o.metadata->>'tenant' = 'demo' AND o.metadata->>'subject' = 'alice'
      AND o.metadata->>'transfer_change_id' = n.data->>'change_id' AND o.metadata ? 'guest_approval';
GRANT SELECT ON public.transfer_test_mail TO transfer_fixture;
SQL
        fi
        if [ "$group" = promotions ] && { [ -z "$suite" ] || [ "$suite" = concurrent ]; }; then
            # The module-level concurrency fixture supplies its own line ID.
            line_password=$(openssl rand -hex 24)
            psql -Xq -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE promotion_fixture LOGIN PASSWORD '$line_password';
CREATE VIEW public.promotion_fixture_lines AS
    SELECT id FROM public.cart_line_item l
    WHERE l.deleted_at IS NULL AND EXISTS (
        SELECT FROM public.cart c WHERE c.id=l.cart_id AND c.completed_at IS NULL
        AND c.metadata->>'tenant'='demo' AND c.metadata->>'subject'='alice'
    ) AND EXISTS (SELECT FROM public.product p WHERE p.handle='concurrent-fixture' AND (p.id=l.product_id OR p.metadata->>'external_id'=l.product_id)) AND l.id LIKE 'cali_%';
GRANT SELECT, UPDATE(id) ON public.promotion_fixture_lines TO promotion_fixture;
SQL
        fi
        if [ "$group" = payments ]; then
            reader_password=$(openssl rand -hex 24)
            psql -Xq -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE payment_fixture LOGIN PASSWORD '$reader_password';
CREATE VIEW public.current_fixture_sessions AS
    SELECT s.id, s.status, s.payment_collection_id FROM public.payment_session s
    JOIN public.payment_collection c ON c.id = s.payment_collection_id
    WHERE c.metadata->>'tenant' = 'demo' AND c.metadata->>'subject' = 'alice'
      AND c.deleted_at IS NULL AND s.deleted_at IS NULL;
GRANT SELECT ON public.current_fixture_sessions TO payment_fixture;
SQL
        fi
        cp -R upstream "$work/"
        (
            cd "$work/upstream"
            unset PGPASSWORD
            export COMMERCE_SUBJECT=native MARKET_BASE="$shop_base" FIXTURE="$work/upstream/fixtures.json"
            npm ci --ignore-scripts --no-audit --no-fund --prefer-offline
            if [ -n "$suite" ]; then
                set -- "native${group:+/$group}/$suite.test.mjs"
            else
                set -- "native${group:+/$group}"/*.test.mjs
            fi
            [ -f "$1" ] || { echo 'No contract tests found in this group' >&2; exit 2; }
            if [ -n "${reset_password:-}" ]; then export INVENTORY_FIXTURE_PASSWORD="$reset_password"; fi
            if [ -n "${export_password:-}" ]; then export CATALOG_FIXTURE_PASSWORD="$export_password"; fi
            if [ -n "${mailbox_password:-}" ]; then export TRANSFER_FIXTURE_PASSWORD="$mailbox_password"; fi
            if [ -n "${line_password:-}" ]; then export PROMOTION_FIXTURE_PASSWORD="$line_password"; fi
            if [ -n "${reader_password:-}" ]; then export PAYMENT_FIXTURE_PASSWORD="$reader_password"; fi
            node --test --test-concurrency=1 "$@"
        ) ;;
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
            if [ "${MARKET_TELEMETRY:-off}" = otlp ]; then
                blood run checks/telemetry.blood -- "$work/operations"
            fi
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
    *) echo 'Usage: sh run.sh [preflight|verify|contracts|models|migration|native|legacy|prototype|blood COMMAND...|openapi|metrics|serve|boundary|upstream|confirmed|parity|collections|buyget|variant-reads|tier-reads|group-membership|customer-profile|store-addresses|payment-sessions|pending-checkout|session-switch|locations|providers|currencies|region-admin|region-reads|compare]' >&2; exit 2 ;;
esac
