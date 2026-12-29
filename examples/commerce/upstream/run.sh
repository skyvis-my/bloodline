if [ "$1" = parity ]; then
    # The pinned views suite enables the Medusa view routes before boot.
    if [ "$#" = 1 ]; then export MEDUSA_FF_VIEW_CONFIGURATIONS=true; fi
    for suite in "$@"; do
        if [ "$suite" = columns ]; then export MEDUSA_FF_VIEW_CONFIGURATIONS=true; fi
        if [ "$suite" = shipping-option ]; then export MARKET_SHIPPING_SUITE=1; fi
    done
    export MARKET_REFERENCE_PORT=${PARITY_MEDUSA_PORT:-18529}
    check_port PARITY_MEDUSA_PORT "$MARKET_REFERENCE_PORT"
    psql -Xq -v ON_ERROR_STOP=1 <<'SQL'
INSERT INTO market.channels(tenant,id,name,kind,currency) VALUES ('demo','retail','Retail','retail','usd');
INSERT INTO market.store_channels VALUES ('demo','retail');
SQL
elif [ "$1" != collections ]; then
    psql -Xq -v ON_ERROR_STOP=1 -f upstream/visibility/channels.sql
fi
if [ "$1" = parity ] || [ "$1" = region-admin ] || [ "$1" = region-reads ]; then export MARKET_REGION_SUITE=1; fi
export MARKET_BASE="$shop_base"
if [ "$1" = upstream ] || [ "$1" = payment-sessions ] || [ "$1" = pending-checkout ] || [ "$1" = session-switch ]; then
    export MARKET_PENDING_PROVIDER="$work/upstream/pending-auth"
fi
if [ "$1" = currencies ]; then export MARKET_CURRENCY_SUITE=1; fi
if [ "$1" = locations ] || [ "$1" = providers ]; then
    export MARKET_LOCATION_SUITE=1 MARKET_REGION_SUITE=1
fi
if [ "$1" = providers ] || [ "${MARKET_SHIPPING_SUITE:-}" = 1 ]; then
    export MARKET_SHIPPING_SUITE=1
    psql -Xq -v ON_ERROR_STOP=1 -f upstream/locations/providers.sql
fi
export MARKET_FIXTURES="$work/upstream/fixtures.json"
if [ "$1" = upstream ]; then export MARKET_CART_FIELDS="$work/upstream/cart/middlewares.ts"; fi
cp -R upstream "$work/"
(cd "$work/upstream" && npm ci --ignore-scripts --no-audit --no-fund)
cd ../../extensions/borm/commerce
. ./start-medusa.sh
if [ "$1" = parity ]; then
    if [ "$#" = 1 ]; then
        set -- "$work/upstream/parity"/*/run.test.mjs
    else
        shift
        for suite in "$@"; do
            case "$suite" in ""|*[!a-z0-9-]*) echo "Invalid suite name" >&2; exit 2 ;; esac
            shift
            set -- "$@" "$work/upstream/parity/$suite/run.test.mjs"
        done
    fi
    # The original test starts with an empty profile table. Run it before
    # product fixtures create their own profiles in this disposable database.
    for suite in "$@"; do
        if [ "$suite" = "$work/upstream/parity/shipping-profile/run.test.mjs" ]; then
            psql -Xq -v ON_ERROR_STOP=1 -d medusa -c "DELETE FROM public.shipping_profile WHERE type='default'"
            node --test "$suite" || profile_failed=1
        fi
    done
    for suite in "$@"; do
        shift
        # Settings tests clear Medusa's default translatable fields. Run them
        # after the translation API suite, which needs the original defaults.
        case "$suite" in
            */shipping-profile/run.test.mjs) ;;
            */translation-settings/run.test.mjs) settings_suite=$suite ;;
            *) set -- "$@" "$suite" ;;
        esac
    done
    if [ "$#" -gt 0 ]; then node --test --test-concurrency=1 "$@"; fi
    if [ -n "${settings_suite:-}" ]; then node --test "$settings_suite"; fi
    if [ "${profile_failed:-0}" = 1 ]; then exit 1; fi
    exit
fi
if [ "$1" = providers ]; then node --test "$work/upstream/fulfillment/fulfillment-provider.test.mjs"; fi
if [ "$1" = locations ]; then
    node --test "$work/upstream/locations/location-http.test.mjs"
    node --test "$work/upstream/locations/inventory-levels.test.mjs"
    node --experimental-strip-types --test "$work/upstream/locations/location-module.test.mjs"
fi
if [ "$1" = currencies ]; then node --test --test-concurrency=1 "$work/upstream/currency/currency-module.test.mjs" "$work/upstream/currency/currency.test.mjs"; fi
if [ "$1" = region-admin ]; then node --test "$work/upstream/regions/region-module.test.mjs"; fi
if [ "$1" != upstream ]; then
    node "$work/upstream"/*/"$1.mjs"
else
    node --test --test-concurrency=1 "$work/upstream/parity/feature-flags/run.test.mjs" "$work/upstream/parity/modules/run.test.mjs" "$work/upstream/parity/shipping-option-type/run.test.mjs" "$work/upstream/currency/currency.test.mjs" "$work/upstream/customers/customer.test.mjs" "$work/upstream/store/store.test.mjs" "$work/upstream/store/store-profile.test.mjs" "$work/upstream/payments/payment.test.mjs"
    node --test "$work/upstream/parity/locale/run.test.mjs"
fi
