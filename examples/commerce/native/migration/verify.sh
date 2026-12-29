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
for ddl in admin/migrations/*/*.sql; do sql -d legacy -f "$ddl"; done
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
for ddl in native/sql/*.sql native/admin/*/*.sql native/grants.sql native/worker/*.sql native/payments/*.sql; do
    sql -d target -f "$ddl"
done
sql -d target -1 -f "$work/market.sql" > /dev/null

import() { sql -d target -v source_fenced=true -v apply="$1" -f native/migration/import.sql; }
state() {
    sql -d target -At -c "SELECT
        (SELECT count(*) FROM public.product),
        (SELECT count(*) FROM public.cart),
        (SELECT count(*) FROM public.\"order\"),
        (SELECT count(*) FROM public.capture),
        (SELECT count(*) FROM public.refund),
        (SELECT last_value FROM public.order_display_id_seq),
        (SELECT is_called FROM public.order_display_id_seq),
        to_regnamespace('commerce_import') IS NOT NULL;"
}
initial=$(state)
import false >"$work/rehearsal.log" || { cat "$work/rehearsal.log"; exit 1; }
[ "$(state)" = "$initial" ]
import false >"$work/rehearsal.log" || { cat "$work/rehearsal.log"; exit 1; }
[ "$(state)" = "$initial" ]

fails_with() {
    if import true >"$work/import.log" 2>&1; then
        echo "Import unexpectedly accepted $1" >&2
        exit 1
    fi
    grep -q "$2" "$work/import.log" || { cat "$work/import.log"; exit 1; }
}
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

import true >"$work/apply.log" || { cat "$work/apply.log"; exit 1; }
committed=$(state)
[ "$committed" = '2|2|1|1|1|2|f|t' ]
fails_with 'second application' 'already has a committed commerce import'
[ "$(state)" = "$committed" ]
sql -d target -f native/migration/assertions.sql
sql -d target -c 'DROP SCHEMA market CASCADE;' >/dev/null 2>&1
sql -d target -f native/checks/storage.sql
sql -d target -f native/migration/assertions.sql
echo 'Verified commerce import reconciliation, repeatable rehearsal, rollback, conflicts and runtime reads'
