SET LOCAL search_path = hp, pg_catalog, public;
-- Readiness gate. Every check is a catalog lookup, so a half-migrated or tampered
-- schema answers false instead of raising on a missing object.
CREATE FUNCTION hp.ready()
RETURNS boolean
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, hp, pg_temp
AS $$
DECLARE
    hp_ns oid;
    post_oid oid;
    post_acl aclitem[];
    post_config text[];
BEGIN
    hp_ns := to_regnamespace('hp');
    IF hp_ns IS NULL THEN
        RETURN false;
    END IF;

    IF EXISTS (
        SELECT 1
        FROM unnest(ARRAY[
            'accounts', 'instructions', 'receipts', 'journal', 'audit', 'outbox',
            'discrepancies', 'members', 'approvals', 'openings', 'balance_drift',
            'limits', 'captures', 'holds', 'reversals', 'lease_tokens', 'redrives', 'currencies',
            'delivery_health', 'reconciliation'
        ]::text[]) AS wanted(name)
        WHERE NOT EXISTS (
            SELECT 1
            FROM pg_class AS c
            WHERE c.relnamespace = hp_ns AND c.relname = wanted.name
              AND c.relkind IN ('r', 'p', 'v', 'm') AND c.relpersistence = 'p'
        )
    ) THEN
        RETURN false;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_trigger AS t JOIN pg_class AS c ON c.oid = t.tgrelid
        WHERE c.relnamespace = hp_ns AND c.relname = 'journal'
          AND t.tgname = 'journal_check_insert'
          AND NOT t.tgisinternal AND t.tgconstraint <> 0::oid
          AND t.tgdeferrable AND t.tginitdeferred AND t.tgenabled = 'O'
    ) THEN
        RETURN false;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_trigger AS t JOIN pg_class AS c ON c.oid = t.tgrelid
        WHERE c.relnamespace = hp_ns AND c.relname = 'instructions'
          AND t.tgname = 'journal_check_posting'
          AND NOT t.tgisinternal AND t.tgconstraint <> 0::oid
          AND t.tgdeferrable AND t.tginitdeferred AND t.tgenabled = 'O'
    ) THEN
        RETURN false;
    END IF;

    -- Covers the journal immutability and account guards too: a disabled guard is
    -- not a guard, whichever table it sits on.
    IF EXISTS (
        SELECT 1
        FROM pg_trigger AS t JOIN pg_class AS c ON c.oid = t.tgrelid
        WHERE c.relnamespace = hp_ns AND NOT t.tgisinternal AND t.tgenabled = 'D'
    ) THEN
        RETURN false;
    END IF;

    -- One posting per instruction, so a fresh idempotency key cannot debit twice.
    IF NOT EXISTS (
        SELECT 1
        FROM pg_index AS x
        JOIN pg_class AS i ON i.oid = x.indexrelid
        JOIN pg_class AS t ON t.oid = x.indrelid
        WHERE t.relnamespace = hp_ns AND t.relname = 'receipts' AND i.relkind = 'i'
          AND x.indisunique AND x.indisvalid AND x.indislive
          AND NOT x.indisprimary AND x.indpred IS NULL
          AND (SELECT array_agg(a.attname::text ORDER BY s.ord)
               FROM unnest(x.indkey::int[]) WITH ORDINALITY AS s(attnum, ord)
               JOIN pg_attribute AS a ON a.attrelid = x.indrelid AND a.attnum = s.attnum
              ) = ARRAY['tenant', 'instruction']::text[]
    ) THEN
        RETURN false;
    END IF;

    -- A null proacl is the default grant to PUBLIC, so the list has to exist.
    post_oid := to_regprocedure('hp.post(text,text,text,text)');
    IF post_oid IS NULL THEN
        RETURN false;
    END IF;
    SELECT proacl, proconfig INTO post_acl, post_config
      FROM pg_proc
     WHERE oid = post_oid;
    IF post_acl IS NULL OR EXISTS (
        SELECT 1
        FROM aclexplode(post_acl) AS g
        WHERE g.grantee = 0::oid AND g.privilege_type IN ('USAGE', 'EXECUTE')
    ) THEN
        RETURN false;
    END IF;
    IF NOT EXISTS (
        SELECT 1
        FROM unnest(post_config) AS pinned(setting)
        WHERE split_part(pinned.setting, '=', 1) = 'search_path'
    ) THEN
        RETURN false;
    END IF;

    -- A null relacl is owner-only, so only explicit grants count against money paths.
    IF EXISTS (
        SELECT 1
        FROM (
            SELECT g.grantee AS grantee, g.privilege_type AS priv
            FROM pg_class AS c
            JOIN LATERAL aclexplode(c.relacl) AS g ON true
            WHERE c.relnamespace = hp_ns AND c.relkind IN ('r', 'p', 'v', 'm')
            UNION ALL
            SELECT g.grantee, g.privilege_type
            FROM pg_attribute AS a
            JOIN pg_class AS c ON c.oid = a.attrelid
            JOIN LATERAL aclexplode(a.attacl) AS g ON true
            WHERE c.relnamespace = hp_ns AND c.relkind IN ('r', 'p', 'v', 'm')
              AND a.attnum > 0 AND NOT a.attisdropped
        ) AS guarded
        WHERE guarded.priv IN ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE')
          AND (guarded.grantee = 0::oid
               OR guarded.grantee IN (SELECT r.oid FROM pg_roles AS r WHERE r.rolname = 'hp_maker'))
    ) THEN
        RETURN false;
    END IF;

    IF NOT EXISTS (SELECT FROM pg_trigger WHERE tgrelid=to_regclass('hp.instructions')
                   AND tgname='posting_evidence_check' AND tgenabled='O' AND tgdeferrable AND tginitdeferred)
       OR NOT EXISTS (SELECT FROM pg_roles WHERE rolname='hp_maker')
       OR NOT has_function_privilege('hp_maker',post_oid,'EXECUTE') THEN
        RETURN false;
    END IF;
    RETURN true;
END;
$$;

COMMENT ON FUNCTION hp.ready() IS 'Required relations, live guards, receipt uniqueness and restricted grants are in place.';

-- Nothing in the schema stays callable by PUBLIC afterwards, including entry points
-- that later migrations add for the same owner.
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA hp FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA hp REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
GRANT EXECUTE ON FUNCTION hp.ready() TO hp_maker;
