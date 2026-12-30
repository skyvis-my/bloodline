#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
umask 077
work=$(mktemp -d /tmp/commerce-import.XXXXXX)
cleanup() {
    pg_ctl -D "$work/db" -m immediate -w stop >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
unset PGSERVICE PGSERVICEFILE PGOPTIONS PGPASSWORD
export PGHOST="$work" PGPORT=${COMMERCE_IMPORT_PGPORT:-5432} PGUSER=postgres PGDATABASE=postgres
initdb -D "$work/db" -U postgres -A trust >/dev/null
pg_ctl -D "$work/db" -o "-h '' -p $PGPORT -k $work" -l "$work/postgres.log" -w start >/dev/null
sql() { psql -Xq -v ON_ERROR_STOP=1 "$@"; }

sql -c 'CREATE ROLE shop; CREATE ROLE shop_worker;'
createdb legacy
createdb target
for ddl in admin/migrations/*/*.sql; do
    # Match the standalone market profile in run.sh.
    [ "$ddl" != admin/migrations/99/99_parity_lanes.sql ] || continue
    sql -d legacy -f "$ddl"
done
sql -d legacy -1 -f native/migration/fixture.sql
if sql -d legacy -f native/migration/source-check.sql >"$work/source.log" 2>&1; then
    echo 'Expected source check to reject an unfinished legacy task' >&2
    exit 1
fi
grep -q 'unfinished or quarantined legacy Critical task' "$work/source.log"
sql -d legacy -c "UPDATE critical.tasks SET state='done';"
sql -d legacy -f native/migration/source-check.sql
pg_dump --schema=market --no-owner --no-acl -f "$work/market.sql" legacy

sql -d target -1 -f prototype/medusa/schema.sql
for ddl in native/sql/*.sql native/admin/*/*.sql native/grants.sql native/worker/*.sql native/payments/*.sql native/workflow/store.sql native/workflow/compensate.sql; do
    sql -d target -f "$ddl"
done
sql -d target -1 -f "$work/market.sql" > /dev/null

cat >"$work/allocations.csv" <<'CSV'
tenant,order_id,line_id,stock_level_id,quantity,evidence_ref
demo,cart_11111111111111111111111111111111,item_order,shelf-miso,1,warehouse-ledger:demo-east
demo,cart_11111111111111111111111111111111,item_order,west-miso,0.5,warehouse-ledger:demo-west
CSV
cat >"$work/requirements.csv" <<'CSV'
tenant,order_id,line_id,inventory_source,inventory_item_id,units_per_item,evidence_ref
demo,cart_11111111111111111111111111111111,item_order,warehouse,miso,1.5,checkout-assembly:demo
CSV

import() {
    allocations=${3-$work/allocations.csv}
    requirements=${4-$work/requirements.csv}
    set -- -d target -v source_fenced=true -v apply="$1" \
        -v inventory_disjoint="${2:-true}" -f native/migration/inventory-evidence.sql
    if [ -n "$requirements" ]; then
        set -- "$@" -c "\\copy pg_temp.migration_inventory_requirements FROM '$requirements' WITH (FORMAT csv, HEADER MATCH)"
    fi
    if [ -n "$allocations" ]; then
        set -- "$@" -c "\\copy pg_temp.migration_inventory_evidence FROM '$allocations' WITH (FORMAT csv, HEADER MATCH)"
    fi
    sql "$@" -f native/migration/import.sql
}
state() {
    sql -d target -At -c "SELECT
        (SELECT count(*) FROM public.product),
        (SELECT count(*) FROM public.product_variant),
        (SELECT count(*) FROM public.inventory_level),
        (SELECT count(*) FROM public.price),
        (SELECT count(*) FROM public.promotion),
        (SELECT count(*) FROM public.cart),
        (SELECT count(*) FROM public.\"order\"),
        (SELECT count(*) FROM public.capture),
        (SELECT count(*) FROM public.refund),
        (SELECT last_value FROM public.order_display_id_seq),
        (SELECT is_called FROM public.order_display_id_seq),
        to_regnamespace('commerce_import') IS NOT NULL;"
}
initial=$(state)
import false true "$work/allocations.csv" >"$work/rehearsal.log" || { cat "$work/rehearsal.log"; exit 1; }
[ "$(state)" = "$initial" ]
import false true "$work/allocations.csv" >"$work/rehearsal.log" || { cat "$work/rehearsal.log"; exit 1; }
[ "$(state)" = "$initial" ]

fails_with() {
    if import true true "${3-$work/allocations.csv}" "${4-$work/requirements.csv}" >"$work/import.log" 2>&1; then
        echo "Import unexpectedly accepted $1" >&2
        exit 1
    fi
    grep -q "$2" "$work/import.log" || { cat "$work/import.log"; exit 1; }
}
if import true false >"$work/import.log" 2>&1; then
    echo 'Import unexpectedly accepted unattested counter and warehouse balances' >&2
    exit 1
fi
grep -q 'Verify disjoint physical balances' "$work/import.log"
sql -d target -c "CREATE TABLE market.extra_records (id integer); INSERT INTO market.extra_records VALUES (1);"
fails_with 'unsupported table data' 'Unsupported populated legacy tables: extra_records'
sql -d target -c 'DROP TABLE market.extra_records;'
sql -d target -c "UPDATE market.products SET metadata='{\"tenant\":\"other\"}' WHERE tenant='demo';"
fails_with 'reserved product metadata' 'Unsupported product identifier'
sql -d target -c "UPDATE market.products SET metadata='{\"shelf\":\"east\"}' WHERE tenant='demo';"
sql -d target -c "INSERT INTO public.customer(id,email,has_account,metadata)
    VALUES ('conflict','legacybuyer@example.test',true,'{\"tenant\":\"third\"}');"
fails_with 'customer email conflict' 'Customer subject or email conflicts'
sql -d target -c "DELETE FROM public.customer WHERE id='conflict';"
[ "$(state)" = "$initial" ]

sql -d target -c "UPDATE market.stock_levels SET reserved=1 WHERE tenant='demo';"
fails_with 'unexplained reserved stock' 'unreconciled inventory reservations'
sql -d target -c "UPDATE market.stock_levels SET reserved=0 WHERE tenant='demo';"
sql -d target -c "UPDATE market.quantity_prices SET list_id=NULL;"
fails_with 'standalone quantity price' 'standalone or regional quantity price'
sql -d target -c "UPDATE market.quantity_prices SET list_id='legacy-sale';"
sql -d target -c "UPDATE market.price_rules SET promotion_used=1 WHERE tenant='second';"
fails_with 'unsupported promotion usage state' 'Unsupported legacy coupon or promotion configuration'
sql -d target -c "UPDATE market.price_rules SET promotion_used=0 WHERE tenant='second';"
fails_with 'unlinked historical variant with no inventory evidence' 'require purchase-time inventory requirements' '' ''
fails_with 'warehouse allocations without purchase-time requirements' 'must match the order status, tenant, line, component and stock level' "$work/allocations.csv" ''
fails_with 'missing warehouse allocation evidence' 'require the original warehouse allocation' ''
sed 's/,west-miso,0.5,/,west-miso,0.25,/' "$work/allocations.csv" >"$work/short.csv"
fails_with 'incomplete warehouse allocation' 'require the original warehouse allocation' "$work/short.csv"
sed '/west-miso/s/^demo,/second,/' "$work/allocations.csv" >"$work/cross-tenant.csv"
fails_with 'cross-tenant warehouse allocation' 'must match the order status, tenant, line, component and stock level' "$work/cross-tenant.csv"
sed 's/,warehouse,miso,1.5,/,counter,miso,1,/' "$work/requirements.csv" >"$work/counter.csv"
fails_with 'warehouse allocations for a counter line' 'must match the order status, tenant, line, component and stock level' "$work/allocations.csv" "$work/counter.csv"
import false true '' "$work/counter.csv" >"$work/rehearsal.log" || { cat "$work/rehearsal.log"; exit 1; }
sql -d target -c "UPDATE market.variant_inventory SET required_quantity=2 WHERE tenant='second';"
import false >"$work/rehearsal.log" || { cat "$work/rehearsal.log"; exit 1; }
sql -d target -c "UPDATE market.variant_inventory SET required_quantity=1.5 WHERE tenant='second';"
sql -d target -c "UPDATE market.stock_levels SET checkout_reserved=2,reserved=2 WHERE tenant='second';"
fails_with 'inconsistent checkout hold ledger' 'Warehouse checkout holds do not reconcile'
sql -d target -c "UPDATE market.stock_levels SET checkout_reserved=1.5,reserved=1.5 WHERE tenant='second';"
sql -d target -c "UPDATE market.orders SET items=jsonb_set(items,'{0,discount}','241') WHERE tenant='demo';"
fails_with 'line discount larger than quote discount' 'Historical line discounts do not reconcile'
sql -d target -c "UPDATE market.orders SET items=jsonb_set(items,'{0,discount}','101') WHERE tenant='demo';"
fails_with 'line discount differs from completed cart' 'line discount disagrees with the completed cart price snapshot'
sql -d target -c "UPDATE market.orders SET items=jsonb_set(items,'{0,discount}','100') WHERE tenant='demo';"
sql -d target -c "UPDATE market.orders SET items=jsonb_set(items,'{0,id}',to_jsonb('other'::text)) WHERE tenant='demo';"
fails_with 'historical variant line identifier mismatch' 'Historical order lines do not match the completed cart'
sql -d target -c "UPDATE market.orders SET items=jsonb_set(items,'{0,id}',to_jsonb('item_order'::text)) WHERE tenant='demo';"
[ "$(state)" = "$initial" ]

# Inject a late failure after catalog, cart, order, capture and sequence writes.
sql -d target <<'SQL'
CREATE FUNCTION public.fail_migration_refund() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'injected late refund failure';
END $$;
CREATE TRIGGER fail_migration_refund BEFORE INSERT ON public.refund
FOR EACH ROW EXECUTE FUNCTION public.fail_migration_refund();
SQL
fails_with 'late refund failure' 'injected late refund failure'
[ "$(state)" = "$initial" ]
sql -d target -c 'DROP TRIGGER fail_migration_refund ON public.refund; DROP FUNCTION public.fail_migration_refund();'

import true true "$work/allocations.csv" >"$work/apply.log" || { cat "$work/apply.log"; exit 1; }
committed=$(state)
[ "$committed" = '2|4|5|7|2|3|2|1|1|3|f|t' ]
fails_with 'second application' 'already has a committed commerce import'
[ "$(state)" = "$committed" ]
sql -d target -f native/migration/assertions.sql
sql -d target -c 'DROP SCHEMA market CASCADE;' >/dev/null 2>&1
sql -d target -f native/checks/storage.sql
sql -d target -f native/migration/assertions.sql
echo 'Verified commerce import reconciliation, repeatable rehearsal, rollback, conflicts and runtime reads'
