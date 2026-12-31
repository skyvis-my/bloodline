-- Lane p05_product (admin): the two product-admin read/write shapes that the shared catalog
-- package does not carry. Both replace a native/admin/catalog function after it is defined,
-- because native/install.sh installs native/admin/*/*.sql in directory order and
-- lane-product-admin sorts after catalog. Untouched requests delegate unchanged, so the
-- existing catalog-admin and paired suites keep their behaviour.

-- GET /admin/products?with_deleted=true&deleted_at[$gt]=<date>
--
-- shop.catalog_products_page filters on p.deleted_at IS NULL and shop.catalog_product_filters
-- refuses both keys, so the deleted catalog was unreadable through Admin HTTP. Medusa returns a
-- soft-deleted row only when the caller asks for it, so the opt-in stays required: a request that
-- names deleted_at without with_deleted=true, or names either key with a value that is not one
-- usable string, is refused before any product row is read.
CREATE FUNCTION shop.p05_admin_deleted_horizon(body jsonb)
RETURNS TABLE (include_deleted boolean, horizon timestamptz)
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    flag text;
    bound text;
    moment timestamptz;
BEGIN
    IF NOT (body ? 'with_deleted' OR body ? 'deleted_at[$gt]') THEN
        RETURN QUERY SELECT false, NULL::timestamptz;
        RETURN;
    END IF;
    IF body ? 'with_deleted' THEN
        IF jsonb_typeof(body->'with_deleted') <> 'string'
           OR (body->>'with_deleted') NOT IN ('true','false') THEN
            PERFORM shop.reject(400);
        END IF;
        flag := body->>'with_deleted';
    END IF;
    IF body ? 'deleted_at[$gt]' THEN
        -- The dispatcher folds a repeated query name into an array, and one lower bound is all
        -- this read can answer with.
        IF jsonb_typeof(body->'deleted_at[$gt]') <> 'string' THEN PERFORM shop.reject(400); END IF;
        bound := body->>'deleted_at[$gt]';
        BEGIN
            IF bound COLLATE "C" ~ '^\d{4}-\d{2}-\d{2}([ T]\d{2}:\d{2}(:\d{2}([.]\d{1,6})?)?(Z|[+-]\d{2}:?\d{2})?)?$' THEN
                moment := bound::timestamptz;
            ELSIF bound COLLATE "C" ~ '^\d{1,2}-\d{1,2}-\d{4}$' THEN
                moment := to_date(bound,'MM-DD-YYYY') AT TIME ZONE 'UTC';
            ELSE
                PERFORM shop.reject(400);
            END IF;
        EXCEPTION WHEN others THEN
            PERFORM shop.reject(400);
        END;
    END IF;
    -- A date bound is meaningless without the opt-in: live rows carry no deleted_at to compare.
    IF bound IS NOT NULL AND flag IS DISTINCT FROM 'true' THEN PERFORM shop.reject(400); END IF;
    RETURN QUERY SELECT flag = 'true', moment;
END;
$$;

CREATE OR REPLACE FUNCTION shop.api_get_products(t text, who text, rid text, sub_id text,
    third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    scope record;
    filters jsonb;
    term text;
    sort_key text;
    selected text[];
    page_limit integer;
    page_offset integer;
    result jsonb;
BEGIN
    SELECT * INTO STRICT scope FROM shop.p05_admin_deleted_horizon(body);
    IF NOT scope.include_deleted AND scope.horizon IS NULL THEN
        RETURN shop.catalog_products_page(t,body,false);
    END IF;
    -- Every other filter keeps the shared validator, including its refusal of an unknown name, so
    -- the deleted branch cannot accept a filter the live branch would have rejected.
    filters := shop.catalog_product_filters(body - ARRAY['with_deleted','deleted_at[$gt]']);
    term := nullif(filters->>'q','');
    sort_key := coalesce(filters->>'order','id');
    selected := shop.catalog_product_fields(filters->>'fields');
    IF (term IS NOT NULL AND (octet_length(term) > 64 OR term <> btrim(term) OR term ~ '[[:cntrl:]]'))
       OR (filters ? 'limit' AND filters->>'limit' !~ '^[0-9]{1,7}$')
       OR (filters ? 'offset' AND filters->>'offset' !~ '^[0-9]{1,7}$')
       OR sort_key COLLATE "C" !~ '^-?(id|created_at|updated_at)$' THEN
        PERFORM shop.reject(400);
    END IF;
    page_limit := coalesce((filters->>'limit')::integer, CASE WHEN term IS NULL THEN 50 ELSE 20 END);
    page_offset := coalesce((filters->>'offset')::integer, 0);
    IF page_limit NOT BETWEEN 0 AND 200 OR page_offset NOT BETWEEN 0 AND 1000000 THEN
        PERFORM shop.reject(400);
    END IF;

    WITH matches AS (
        SELECT p AS product, p.metadata->>'external_id' AS id, p.created_at, p.updated_at
        FROM public.product p
        WHERE p.metadata->>'tenant' = t AND p.metadata ? 'external_id'
          AND (p.deleted_at IS NULL OR scope.include_deleted)
          AND (scope.horizon IS NULL OR p.deleted_at IS NULL OR p.deleted_at > scope.horizon)
          AND (body->'deleted_at[$gt]' IS NULL OR p.deleted_at IS NOT NULL)
          AND (term IS NULL OR strpos(lower(p.title),lower(term)) > 0
            OR strpos(lower(coalesce(p.description,'')),lower(term)) > 0 OR EXISTS (
                SELECT FROM public.product_variant v
                WHERE v.product_id = p.id
                  AND (v.deleted_at IS NULL OR v.deleted_at > scope.horizon)
                  AND strpos(lower(coalesce(v.metadata->>'sku', v.sku)),lower(term)) > 0))
          AND (NOT filters ? 'id' OR (filters->'id') ? (p.metadata->>'external_id'))
          AND (NOT filters ? 'title' OR (filters->'title') ? p.title)
          AND (NOT filters ? 'handle' OR (filters->'handle') ? p.handle)
          AND (NOT filters ? 'status' OR (filters->'status') ? p.status)
          AND (NOT filters ? 'external_id' OR (filters->'external_id') ? p.external_id)
          AND (NOT filters ? 'is_giftcard' OR filters->>'is_giftcard' = p.is_giftcard::text)
          AND shop.catalog_product_variants_match(p.id, filters)
    ), page AS (
        SELECT * FROM matches ORDER BY
            CASE WHEN sort_key = '-created_at' THEN created_at END DESC,
            CASE WHEN sort_key = '-updated_at' THEN updated_at END DESC,
            CASE WHEN sort_key = 'created_at' THEN created_at END,
            CASE WHEN sort_key = 'updated_at' THEN updated_at END,
            CASE WHEN sort_key = 'id' THEN id END,
            CASE WHEN sort_key = '-id' THEN id END DESC
        LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object('count', (SELECT count(*) FROM matches), 'limit', page_limit,
        'offset', page_offset,
        'products', coalesce(jsonb_agg(shop.catalog_product_document(t, page.product,
            jsonb_strip_nulls(jsonb_build_object('unit_price', base.unit_price, 'stock', base.stock)),
            selected) ORDER BY page.id), '[]'::jsonb)) INTO result
    FROM page LEFT JOIN LATERAL shop.product_rows(t, false, page.id) base ON true;
    IF term IS NOT NULL THEN result := result || jsonb_build_object('q',term); END IF;
    RETURN result;
END;
$$;

-- DELETE /admin/products/:id/variants/:variant
--
-- Medusa answers this route with object "variant" and the owning product as parent, and it
-- answers an unknown variant handle with the same success shape instead of 404: the caller asked
-- for a state that already holds. The retired rows, the guards on live carts and draft orders and
-- the tenant scope stay exactly where shop.catalog_variant_delete put them; only the document and
-- the already-satisfied case change.
CREATE OR REPLACE FUNCTION shop.api_delete_products_id_variants_variant(t text, who text, rid text,
    sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    parent public.product;
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    retired text;
BEGIN
    PERFORM shop.catalog_variant_check_query(query);
    PERFORM shop.catalog_variant_fields(query->>'fields', ARRAY[]::text[]);
    IF body <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    parent := shop.catalog_variant_parent(t, rid, true);
    -- An unknown handle under a product this tenant owns is already deleted. A handle that cannot
    -- name a variant at all is still refused, so a malformed id does not read as a success.
    IF NOT shop.catalog_variant_key(sub_id) THEN PERFORM shop.reject(400); END IF;
    SELECT v.id INTO retired FROM public.product_variant v
    WHERE v.product_id = parent.id AND v.metadata->>'external_id' = sub_id AND v.deleted_at IS NULL;
    IF FOUND THEN PERFORM shop.catalog_variant_delete(t, parent, sub_id); END IF;
    RETURN jsonb_build_object('id', sub_id, 'object', 'variant', 'deleted', true, 'parent',
        jsonb_build_object('id', rid, 'object', 'product', 'title', parent.title,
            'status', parent.status, 'deleted_at', parent.deleted_at,
            'created_at', parent.created_at, 'updated_at', parent.updated_at));
END;
$$;
