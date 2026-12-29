DO $$
DECLARE
    schema_name text;
BEGIN
    IF NOT pg_catalog.has_schema_privilege('banking_app', 'banking', 'USAGE') THEN
        RAISE EXCEPTION 'banking_app is missing USAGE on schema banking';
    END IF;
    IF NOT pg_catalog.has_function_privilege(
        'banking_app',
        'banking.execute(text,text,text,text,text,bigint,text)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'banking_app is missing EXECUTE on banking.execute';
    END IF;

    FOREACH schema_name IN ARRAY ARRAY['banking', 'ledger', 'controls'] LOOP
        IF EXISTS (
            SELECT 1
            FROM pg_catalog.pg_class AS relation
            JOIN pg_catalog.pg_namespace AS namespace ON namespace.oid = relation.relnamespace
            WHERE namespace.nspname = schema_name
              AND relation.relkind IN ('r', 'p', 'v', 'm', 'f')
              AND (
                  pg_catalog.has_table_privilege('banking_app', relation.oid, 'INSERT')
                  OR pg_catalog.has_table_privilege('banking_app', relation.oid, 'UPDATE')
                  OR pg_catalog.has_table_privilege('banking_app', relation.oid, 'DELETE')
                  OR pg_catalog.has_table_privilege('banking_app', relation.oid, 'TRUNCATE')
                  OR pg_catalog.has_table_privilege('banking_app', relation.oid, 'REFERENCES')
                  OR pg_catalog.has_table_privilege('banking_app', relation.oid, 'TRIGGER')
              )
        ) THEN
            RAISE EXCEPTION 'banking_app can write tables in schema %', schema_name;
        END IF;

        IF EXISTS (
            SELECT 1
            FROM pg_catalog.pg_proc AS routine
            JOIN pg_catalog.pg_namespace AS namespace ON namespace.oid = routine.pronamespace
            WHERE namespace.nspname = schema_name
              AND routine.oid <> pg_catalog.to_regprocedure(
                  'banking.execute(text,text,text,text,text,bigint,text)'
              )
              AND pg_catalog.has_function_privilege('banking_app', routine.oid, 'EXECUTE')
        ) THEN
            RAISE EXCEPTION 'banking_app can execute other routines in schema %', schema_name;
        END IF;
    END LOOP;
END $$;
