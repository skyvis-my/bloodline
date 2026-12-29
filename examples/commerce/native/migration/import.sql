\set ON_ERROR_STOP on
\if :{?apply}
\else
\set apply false
\endif
\if :{?source_fenced}
\else
\set source_fenced false
\endif
\if :{?inventory_disjoint}
\else
\set inventory_disjoint false
\endif
\if :source_fenced
\else
DO $$ BEGIN RAISE EXCEPTION 'Freeze and check the legacy source, then set source_fenced=true'; END $$;
\endif

BEGIN;
SET LOCAL search_path = pg_catalog;
SET LOCAL lock_timeout = '5s';
SET LOCAL TIME ZONE 'UTC';
SELECT pg_advisory_xact_lock(8132630457817926);

DO $$
BEGIN
    IF to_regclass('commerce_import.run') IS NOT NULL THEN
        RAISE EXCEPTION 'This target already has a committed commerce import';
    END IF;
    IF to_regclass('market.products') IS NULL OR to_regclass('public.product') IS NULL
       OR to_regprocedure('shop.order_items(text)') IS NULL THEN
        RAISE EXCEPTION 'Restore the legacy market schema alongside a fresh native commerce database';
    END IF;
    IF has_schema_privilege('shop', 'market', 'USAGE')
       OR has_schema_privilege('shop_worker', 'market', 'USAGE') THEN
        RAISE EXCEPTION 'Restore market with --no-acl and an owner separate from the runtime roles';
    END IF;
END $$;

-- Hold source rows stable and exclude competing target writes until commit.
SELECT format('LOCK TABLE %I.%I IN %s MODE;', schemaname, tablename,
              CASE schemaname WHEN 'market' THEN 'SHARE' ELSE 'SHARE ROW EXCLUSIVE' END)
FROM pg_tables
WHERE schemaname IN ('market', 'public', 'critical')
ORDER BY schemaname, tablename
\gexec

CREATE FUNCTION pg_temp.require(valid boolean, problem text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
    IF valid IS DISTINCT FROM true THEN
        RAISE EXCEPTION '%', problem;
    END IF;
END $$;

CREATE TEMP TABLE source_counts (
    source_table text PRIMARY KEY,
    rows bigint NOT NULL,
    handling text NOT NULL
) ON COMMIT DROP;

\ir preflight.sql
\ir catalog.sql
\ir variants.sql
\ir locations.sql
\ir pricing.sql
\ir orders.sql
\ir payments.sql
\ir reconcile.sql

\if :apply
COMMIT;
\echo Commerce import committed
\else
ROLLBACK;
\echo Commerce import rehearsed and rolled back
\endif
