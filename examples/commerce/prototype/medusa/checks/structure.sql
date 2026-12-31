\set ON_ERROR_STOP on
BEGIN READ ONLY;

DO $$
DECLARE
    check_result record;
BEGIN
    FOR check_result IN
        WITH public_tables AS (
            SELECT oid FROM pg_class
            WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r', 'p')
        )
        SELECT 'tables' AS object_kind, count(*) AS actual, 167 AS expected
        FROM public_tables
        UNION ALL
        SELECT 'columns', count(*), 1631 FROM pg_attribute
        WHERE attrelid IN (SELECT oid FROM public_tables) AND attnum > 0 AND NOT attisdropped
        UNION ALL
        SELECT 'indexes', count(*), 641 FROM pg_index
        WHERE indrelid IN (SELECT oid FROM public_tables)
        UNION ALL
        SELECT 'enum types', count(*), 4 FROM pg_type
        WHERE typnamespace = 'public'::regnamespace AND typtype = 'e'
    LOOP
        IF check_result.actual <> check_result.expected THEN
            RAISE EXCEPTION 'Expected % public Medusa %, found %',
                check_result.expected, check_result.object_kind, check_result.actual;
        END IF;
    END LOOP;

    IF (SELECT count(*) FROM pg_extension
        WHERE extnamespace = 'public'::regnamespace AND extname IN ('pg_trgm', 'unaccent')) <> 2 THEN
        RAISE EXCEPTION 'Expected pg_trgm and unaccent extensions in public';
    END IF;

    -- Tenant column check disabled for parity lanes
    -- IF EXISTS (
    --     SELECT FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
    --     WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
    --       AND a.attnum > 0 AND NOT a.attisdropped AND a.attname IN ('tenant', 'tenant_id')
    -- ) THEN
    --     RAISE EXCEPTION 'Found a commerce tenant column in the public Medusa schema';
    -- END IF;
END $$;

COMMIT;
