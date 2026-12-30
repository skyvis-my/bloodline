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

-- The workflow policy and persistence functions must see the same tenant preferences.
BEGIN;
SET LOCAL ROLE shop;
DO $$
BEGIN
    PERFORM shop.p19_cloud_update_announcement_preferences('demo','admin','','','','{"security":false}');
    PERFORM shop.p19_cloud_preferences_update('demo','admin','{"cloud":false}');
    IF shop.p19_cloud_get_announcement_preferences('demo','admin','','','','{}')
        IS DISTINCT FROM '{"announcement_preferences":{"security":false,"feature":true,"cloud":false}}'::jsonb
       OR shop.p19_cloud_preferences_get('second') #> '{announcement_preferences,security}'
        IS DISTINCT FROM 'true'::jsonb THEN
        RAISE EXCEPTION 'Workflow preferences must share one tenant-scoped store';
    END IF;
END $$;
ROLLBACK;
