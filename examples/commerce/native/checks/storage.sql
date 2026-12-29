-- Run after removing the two fault injection triggers.
DO $$
BEGIN
    IF EXISTS (
        SELECT FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
        WHERE c.relnamespace = 'public'::regnamespace AND NOT t.tgisinternal
    ) THEN
        RAISE EXCEPTION 'Unexpected trigger on Medusa tables';
    END IF;
    IF to_regnamespace('market') IS NOT NULL OR EXISTS (
        SELECT FROM pg_class WHERE relnamespace = 'shop'::regnamespace
        AND relkind IN ('r', 'p', 'm', 'f')
    ) THEN
        RAISE EXCEPTION 'Unexpected second commerce store';
    END IF;
END $$;
