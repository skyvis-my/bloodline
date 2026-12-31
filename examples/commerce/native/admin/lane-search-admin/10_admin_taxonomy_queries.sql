-- p06_search admin: the operator taxonomy reads behind GET /admin/product-categories[/{id}].
--
-- This file is applied twice for one database: once by native/install.sh:5 in the
-- native/admin/*/*.sql pass, and again by the explicit lane pass in run.sh (140, 180, 243), which is
-- idempotent for every other lane because the files there are DDL only. So everything here is
-- CREATE OR REPLACE with no transaction control and no RAISE EXCEPTION: an assertion belongs in
-- lane-search-admin/checks/, which neither pass reaches, and which the batch applies by hand.
--
-- Name resolution is safe in both passes. The two LANGUAGE sql bodies below resolve their names at
-- CREATE FUNCTION time, and they only name public.product_category plus shop.admin_category_rows, which
-- this file creates first; shop.reject comes from native/sql/00_core.sql:8, which the native/sql pass
-- loads before any lane dir. Nothing here depends on native/admin/ops, which sorts after lane dirs.
--
-- The store reads in native/sql/65_taxonomy.sql narrow through shop.visible_categories, which drops
-- inactive and internal categories, so they cannot answer an operator list: the pinned admin case
-- filters is_internal=true and expects the internal row back. These reads stay scoped to the tenant the
-- HTTP layer resolved and keep every live row, leaving the caller's filters to narrow them.
--
-- product-category.spec.ts:766 (?order=name) and :779 (?order=-name) are the two declarations this
-- closes. Upstream compares the returned names against a JS localeCompare sort, so the text keys fold
-- case before the raw value: a plain byte order would lead with "Mens" instead of "cashmere" and fail
-- both pins. The sort column is looked up in a closed set and the direction is a boolean branch of a
-- static ORDER BY, so no caller text reaches the statement.

CREATE OR REPLACE FUNCTION shop.admin_category_rows(t text) RETURNS SETOF public.product_category
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT c.* FROM public.product_category c
    WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL;
$$;

CREATE OR REPLACE FUNCTION shop.admin_category_document(t text, c public.product_category) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('id', c.id, 'name', c.name, 'description', c.description,
        'handle', c.handle, 'is_active', c.is_active, 'is_internal', c.is_internal,
        'external_id', c.external_id, 'rank', c.rank, 'created_at', c.created_at,
        'updated_at', c.updated_at, 'parent_category_id', c.parent_category_id,
        'category_children', coalesce((
            SELECT jsonb_agg(jsonb_build_object('id', child.id, 'name', child.name,
                    'handle', child.handle, 'rank', child.rank)
                ORDER BY child.rank, child.id)
            FROM shop.admin_category_rows(t) child WHERE child.parent_category_id = c.id
        ), '[]'::jsonb))
$$;

CREATE OR REPLACE FUNCTION shop.admin_category_fields(input text) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    fields text[] := string_to_array(input, ',');
BEGIN
    IF octet_length(input) NOT BETWEEN 1 AND 256 OR
        NOT fields <@ ARRAY['id','name','description','handle','is_active','is_internal',
            'external_id','rank','created_at','updated_at','parent_category_id','category_children'] OR
        cardinality(fields) <> (SELECT count(DISTINCT one) FROM unnest(fields) AS f(one)) THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN fields;
END;
$$;

-- GET /admin/product-categories: {product_categories, count, offset, limit}. `count` is every row the
-- filters match, never the page length, so a small `limit` shrinks the array and leaves `count`
-- alone. `q` splits on whitespace and each token has to land in `name` or `handle`, the way the
-- free-text filter walks the searchable columns; `parent_category_id=null` asks for the roots.
CREATE OR REPLACE FUNCTION shop.admin_category_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    limit_text text := coalesce(body->>'limit', '50');
    offset_text text := coalesce(body->>'offset', '0');
    ordering text := coalesce(body->>'order', '');
    sort_field text := CASE WHEN ordering = '' THEN 'created_at' ELSE ltrim(ordering, '-') END;
    descending boolean := CASE WHEN ordering = '' THEN true ELSE starts_with(ordering, '-') END;
    term text := btrim(coalesce(body->>'q', ''));
    wanted text := coalesce(body->>'handle', '');
    external text := coalesce(body->>'external_id', body->>'external_id[]');
    parent text := coalesce(body->>'parent_category_id', body->>'parent_category_id[]');
    internal_flag text;
    active_flag text;
    shape CONSTANT text := '^[A-Za-z0-9_.:@+-]{1,128}$';
    picked text[];
    page_limit integer;
    page_offset integer;
    items jsonb;
    item_count bigint;
BEGIN
    IF limit_text !~ '^[0-9]{1,7}$' OR offset_text !~ '^[0-9]{1,7}$' OR
        ordering <> '' AND (ordering NOT IN (sort_field, '-' || sort_field) OR
            sort_field NOT IN ('id','name','handle','external_id','created_at','updated_at','rank')) OR
        octet_length(term) > 128 OR term ~ '[[:cntrl:]]' OR
        (wanted <> '' AND wanted !~ shape) OR (external IS NOT NULL AND external !~ shape) OR
        (parent IS NOT NULL AND parent <> 'null' AND parent !~ shape) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'is_internal' OR body ? 'is_active' THEN
        internal_flag := lower(body->>'is_internal');
        active_flag := lower(body->>'is_active');
        IF (body ? 'is_internal' AND internal_flag NOT IN ('true','false')) OR
            (body ? 'is_active' AND active_flag NOT IN ('true','false')) THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    IF body ? 'fields' THEN picked := shop.admin_category_fields(body->>'fields'); END IF;
    page_limit := limit_text::integer;
    page_offset := offset_text::integer;
    IF page_limit < 1 OR page_limit > 100 OR page_offset > 10000 THEN PERFORM shop.reject(400); END IF;

    WITH tokens AS (
        SELECT word FROM unnest(regexp_split_to_array(term, '\s+')) AS split(word) WHERE term <> ''
    ), matches AS (
        SELECT c AS entry, c.id,
            CASE sort_field
                WHEN 'name' THEN jsonb_build_array(lower(c.name), c.name)
                WHEN 'handle' THEN jsonb_build_array(lower(c.handle), c.handle)
                WHEN 'external_id' THEN jsonb_build_array(lower(c.external_id), c.external_id)
                WHEN 'created_at' THEN to_jsonb(extract(epoch FROM c.created_at))
                WHEN 'updated_at' THEN to_jsonb(extract(epoch FROM c.updated_at))
                WHEN 'rank' THEN to_jsonb(c.rank)
                ELSE to_jsonb(c.id)
            END AS sort_value
        FROM shop.admin_category_rows(t) c
        WHERE (wanted = '' OR c.handle = wanted)
          AND (external IS NULL OR c.external_id = external)
          AND (parent IS NULL OR (parent = 'null' AND c.parent_category_id IS NULL)
              OR c.parent_category_id = parent)
          AND (internal_flag IS NULL OR c.is_internal = (internal_flag = 'true'))
          AND (active_flag IS NULL OR c.is_active = (active_flag = 'true'))
          AND NOT EXISTS (
              SELECT FROM tokens WHERE strpos(lower(c.name), lower(tokens.word)) = 0
                AND strpos(lower(c.handle), lower(tokens.word)) = 0
          )
    ), page AS (
        SELECT * FROM matches ORDER BY CASE WHEN NOT descending THEN sort_value END,
            CASE WHEN descending THEN sort_value END DESC NULLS LAST, id
        LIMIT page_limit OFFSET page_offset
    )
    SELECT coalesce(jsonb_agg(CASE WHEN picked IS NULL THEN shop.admin_category_document(t, row.entry)
            ELSE shop.admin_category_document(t, row.entry) -
                coalesce((SELECT array_agg(key) FROM jsonb_object_keys(
                    shop.admin_category_document(t, row.entry)) AS kept(key)
                 WHERE key <> ALL(picked)), '{}')
            END ORDER BY CASE WHEN NOT descending THEN row.sort_value END,
            CASE WHEN descending THEN row.sort_value END DESC NULLS LAST, row.id), '[]'::jsonb),
        (SELECT count(*) FROM matches)
    INTO items, item_count FROM page row;

    RETURN jsonb_build_object('product_categories', items, 'categories', items,
        'count', item_count, 'limit', page_limit, 'offset', page_offset);
END;
$$;

CREATE OR REPLACE FUNCTION shop.admin_category_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    found jsonb;
BEGIN
    IF rid IS NULL OR rid = '' THEN PERFORM shop.reject(404); END IF;
    SELECT shop.admin_category_document(t, c) INTO found FROM shop.admin_category_rows(t) c
    WHERE c.id = rid;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('product_category', found, 'category', found);
END;
$$;
