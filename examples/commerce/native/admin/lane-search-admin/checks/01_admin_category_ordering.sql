-- p06_search admin: the ordering half of GET /admin/product-categories, proven at the data boundary.
--
-- The pinned upstream bodies (product-category.spec.ts:766 and :779) only claim that the names a
-- caller received are sorted by a comparator applied to those same names, which any one-row answer
-- passes. This proof reads a category set it creates and rolls back, and derives every expectation
-- from those rows rather than from a literal, so it also fails when the read silently returns too
-- little to sort.
--
-- Three claims matter beyond "sorted":
--   * the name key folds case before the raw value, which is what the upstream localeCompare
--     comparator does and what a byte order would get wrong by leading with the capitalised name;
--   * ordering happens before paging, so a small limit yields the leading slice of the ordered set
--     while count keeps reporting every match;
--   * the operator read is not the store read: it returns the internal and the inactive category the
--     tenant's public visibility rule hides, and it returns nothing from another tenant.
--
-- Everything below runs inside a transaction that is rolled back, so no proof row survives.
--
-- This is the post-install proof, and neither install pass reaches it. native/install.sh:5 loads
-- native/admin/*/*.sql and run.sh repeats that lane set idempotently at 140, 180 and 243, so a file one
-- directory deeper is invisible to both: that is where an expectation may RAISE EXCEPTION without being
-- able to abort install_commerce_schema for the other lanes. The handlers it exercises are the
-- CREATE OR REPLACE set in native/admin/lane-search-admin/10_admin_taxonomy_queries.sql, which both
-- passes install, so by the time this runs they exist with the shape asserted below.

BEGIN;

INSERT INTO public.product_category
    (id, name, handle, mpath, is_active, is_internal, rank, metadata, external_id)
VALUES
    ('lane_cat_root', 'Mens Wear', 'lane-mens', 'lane_cat_root', true, false, 0,
        '{"tenant":"lane_admin"}', 'lane-ext-mens'),
    ('lane_cat_internal', 'cashmere', 'lane-cashmere', 'lane_cat_root.lane_cat_internal',
        true, true, 0, '{"tenant":"lane_admin"}', NULL),
    ('lane_cat_draft', 'sweater', 'lane-sweater', 'lane_cat_root.lane_cat_draft',
        false, false, 0, '{"tenant":"lane_admin"}', 'lane-ext-sweater'),
    -- A second tenant carrying the same letters proves the read is narrowed by the resolved tenant
    -- and not by anything the caller could put in the query.
    ('lane_cat_other', 'Elsewhere', 'lane-elsewhere', 'lane_cat_other', true, false, 0,
        '{"tenant":"lane_other"}', NULL);

UPDATE public.product_category SET parent_category_id = 'lane_cat_root'
    WHERE id IN ('lane_cat_internal','lane_cat_draft');

DO $$
DECLARE
    body jsonb;
    found jsonb;
    ascending text[];
    returned text[];
    hidden text;
BEGIN
    SELECT array_agg(name ORDER BY lower(name), name, id) INTO STRICT ascending
        FROM public.product_category WHERE metadata->>'tenant' = 'lane_admin' AND deleted_at IS NULL;
    IF cardinality(ascending) <> 3 THEN
        RAISE EXCEPTION 'Proof needs its three operator-visible categories, found %', cardinality(ascending);
    END IF;

    -- 1. order=name: ascending, and case-folded rather than byte-ordered.
    found := shop.admin_category_list('lane_admin','admin',NULL,'{"order":"name"}'::jsonb);
    SELECT array_agg(row->>'name') INTO STRICT returned
        FROM jsonb_array_elements(found->'product_categories') AS row;
    IF returned IS DISTINCT FROM ascending THEN
        RAISE EXCEPTION 'order=name returned % instead of %', returned, ascending;
    END IF;
    IF found->>'count' <> '3' OR found->>'limit' <> '50' OR found->>'offset' <> '0' THEN
        RAISE EXCEPTION 'order=list reported count % limit % offset %',
            found->>'count', found->>'limit', found->>'offset';
    END IF;
    IF found#>'{product_categories,0,category_children}' IS NULL THEN
        RAISE EXCEPTION 'Operator document carries no children projection';
    END IF;

    -- 2. order=-name reverses a total order, so the descending list is the ascending list flipped.
    found := shop.admin_category_list('lane_admin','admin',NULL,'{"order":"-name"}'::jsonb);
    SELECT array_agg(row->>'name') INTO STRICT returned
        FROM jsonb_array_elements(found->'product_categories') AS row;
    IF returned IS DISTINCT FROM (SELECT array_agg(v ORDER BY n DESC)
        FROM unnest(ascending) WITH ORDINALITY AS k(v, n)) THEN
        RAISE EXCEPTION 'order=-name returned % instead of the exact reverse of %', returned, ascending;
    END IF;

    -- 3. Ordering precedes paging, and count stays on the matches instead of following the page.
    found := shop.admin_category_list('lane_admin','admin',NULL,'{"order":"name","limit":"2"}'::jsonb);
    SELECT array_agg(row->>'name') INTO STRICT returned
        FROM jsonb_array_elements(found->'product_categories') AS row;
    IF returned IS DISTINCT FROM ascending[1:2] OR found->>'count' <> '3' OR found->>'limit' <> '2' THEN
        RAISE EXCEPTION 'limit=2 gave % with count % instead of the leading pair of % with count 3',
            returned, found->>'count', ascending;
    END IF;
    found := shop.admin_category_list('lane_admin','admin',NULL,
        '{"order":"name","limit":"2","offset":"2"}'::jsonb);
    SELECT array_agg(row->>'name') INTO STRICT returned
        FROM jsonb_array_elements(found->'product_categories') AS row;
    IF returned IS DISTINCT FROM ascending[3:3] OR found->>'count' <> '3' OR found->>'offset' <> '2' THEN
        RAISE EXCEPTION 'offset=2 gave % with offset % instead of the tail of the ordered set',
            returned, found->>'offset';
    END IF;
    found := shop.admin_category_list('lane_admin','admin',NULL,'{"order":"-name","limit":"1"}'::jsonb);
    SELECT array_agg(row->>'name') INTO STRICT returned
        FROM jsonb_array_elements(found->'product_categories') AS row;
    IF returned IS DISTINCT FROM ARRAY[ascending[3]] THEN
        RAISE EXCEPTION 'Descending paging gave % instead of the last ascending name %',
            returned, ascending[3];
    END IF;

    -- 4. q narrows the matches and the surviving rows keep the requested direction. A single token
    --    taken from the root name has to reach both the name and the handle column.
    found := shop.admin_category_list('lane_admin','admin',NULL,
        jsonb_build_object('q','lane','order','name'));
    IF found->>'count' <> '3' THEN
        RAISE EXCEPTION 'q on a term every handle carries matched % rows, not 3', found->>'count';
    END IF;
    found := shop.admin_category_list('lane_admin','admin',NULL,
        jsonb_build_object('q','Mens','order','-name'));
    IF found->>'count' <> '1' THEN
        RAISE EXCEPTION 'q=Mens matched % rows, so the free-text filter does not reach name or handle',
            found->>'count';
    END IF;

    -- 5. The operator read keeps what the store read hides: the internal category and the inactive
    --    one, plus the roots the parent_category_id=null spelling asks for.
    found := shop.admin_category_list('lane_admin','admin',NULL,'{"is_internal":"true"}'::jsonb);
    SELECT name INTO hidden FROM public.product_category
        WHERE is_internal AND metadata->>'tenant' = 'lane_admin' AND deleted_at IS NULL;
    IF found->>'count' <> '1' OR found#>>'{product_categories,0,name}' <> hidden THEN
        RAISE EXCEPTION 'is_internal=true gave count % and body %', found->>'count',
            found->'product_categories';
    END IF;
    found := shop.admin_category_list('lane_admin','admin',NULL,'{"is_active":"false"}'::jsonb);
    IF found->>'count' <> '1' THEN
        RAISE EXCEPTION 'is_active=false gave count % instead of the single inactive category',
            found->>'count';
    END IF;
    found := shop.admin_category_list('lane_admin','admin',NULL,'{"parent_category_id":"null"}'::jsonb);
    IF found->>'count' <> '1' THEN
        RAISE EXCEPTION 'parent_category_id=null gave count % instead of the roots', found->>'count';
    END IF;
    found := shop.admin_category_list('lane_admin','admin',NULL,
        '{"parent_category_id":"lane_cat_root","limit":"7"}'::jsonb);
    IF found->>'count' <> '2' THEN
        RAISE EXCEPTION 'parent_category_id on the root gave count % instead of its two children',
            found->>'count';
    END IF;
    found := shop.admin_category_list('lane_admin','admin',NULL,'{"external_id":"lane-ext-sweater"}'::jsonb);
    IF found->>'count' <> '1' OR found#>>'{product_categories,0,id}' <> 'lane_cat_draft' THEN
        RAISE EXCEPTION 'external_id filter gave %', found->'product_categories';
    END IF;

    SELECT (jsonb_array_length((shop.taxonomy_list('lane_admin','category','{}'::jsonb))
        ->'product_categories')) INTO STRICT hidden;
    IF hidden <> '1' THEN
        RAISE EXCEPTION 'The store read exposed % of the tenant''s categories, expected only the public one',
            hidden;
    END IF;

    -- 6. Another tenant''s rows never appear, however the caller orders them.
    found := shop.admin_category_list('lane_admin','admin',NULL,'{"order":"name"}'::jsonb);
    IF EXISTS (SELECT FROM jsonb_array_elements(found->'product_categories') AS row
        WHERE row->>'id' = 'lane_cat_other') THEN
        RAISE EXCEPTION 'Operator list leaked a category belonging to another tenant';
    END IF;

    -- 7. Fail closed. An ordering the read does not name, a doubled sign and a name wider than the
    --    column are refused instead of falling back to some default order, and a boolean filter that
    --    is not a boolean is refused instead of silently dropping the caller''s filter.
    FOREACH hidden IN ARRAY ARRAY['nope','--name','name;DROP TABLE product_category','created_at-'] LOOP
        BEGIN
            PERFORM shop.admin_category_list('lane_admin','admin',NULL,
                jsonb_build_object('order',hidden));
            RAISE EXCEPTION 'order=% was accepted instead of refused', hidden;
            EXCEPTION WHEN SQLSTATE 'BC400' THEN NULL;
        END;
    END LOOP;
    BEGIN
        PERFORM shop.admin_category_list('lane_admin','admin',NULL,'{"is_internal":"yes"}'::jsonb);
        RAISE EXCEPTION 'A non-boolean is_internal was accepted';
        EXCEPTION WHEN SQLSTATE 'BC400' THEN NULL;
    END;
    BEGIN
        PERFORM shop.admin_category_list('lane_admin','admin',NULL,'{"limit":"0"}'::jsonb);
        RAISE EXCEPTION 'A zero limit was accepted';
        EXCEPTION WHEN SQLSTATE 'BC400' THEN NULL;
    END;
    BEGIN
        PERFORM shop.admin_category_list('lane_admin','admin',NULL,'{"fields":"metadata"}'::jsonb);
        RAISE EXCEPTION 'A field the operator document does not carry was accepted';
        EXCEPTION WHEN SQLSTATE 'BC400' THEN NULL;
    END;

    -- 8. The requested field set is the only one that comes back, so a caller narrowing the
    --    projection is not handed the rest of the row.
    found := shop.admin_category_list('lane_admin','admin',NULL,'{"fields":"name","order":"name"}'::jsonb);
    IF EXISTS (SELECT FROM jsonb_array_elements(found->'product_categories') AS row
        WHERE row ? 'parent_category_id' OR row ? 'category_children' OR row ? 'id') THEN
        RAISE EXCEPTION 'fields=name leaked keys: %', found->'product_categories';
    END IF;
END $$;

ROLLBACK;

SELECT 'lane-search-admin category ordering proven';
