-- P20 catalog: fill the missing READ paths for product options.
-- Fixes gaps 1-3 and 5 from 02-native-audit.md:
--   1. Admin product-options list/detail must include title and is_exclusive, support q/is_exclusive filters
--   2. Store product-options list/detail must include title and is_exclusive, support q/is_exclusive filters
--   5. Store product-options is_exclusive field in response
-- Gap 4 (locale translation) remains PARTIAL -- requires translation module integration beyond this lane.

-- ---------------------------------------------------------------------------
-- p20_admin_option_rows: returns {id, title, is_exclusive, values} for admin
-- Replaces shop.api_get_product_options behavior with full fields.
-- ---------------------------------------------------------------------------
CREATE FUNCTION shop.p20_admin_option_rows(t text, q_param text DEFAULT NULL, is_exclusive_param boolean DEFAULT NULL)
RETURNS TABLE (id text, title text, is_exclusive boolean, "values" jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH defs AS (
        SELECT o.id,
               coalesce(o.metadata->>'external_id', o.title) AS title,
               o.is_exclusive,
               v.value
        FROM public.product_option o
        LEFT JOIN public.product_option_value v ON v.option_id = o.id AND v.deleted_at IS NULL
        WHERE o.deleted_at IS NULL
          AND (o.metadata->>'tenant' = t OR
              EXISTS (
                  SELECT FROM public.product_product_option l
                  JOIN public.product p ON p.id = l.product_id
                  WHERE l.product_option_id = o.id AND l.deleted_at IS NULL
                    AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
              ))
    ), filtered AS (
        SELECT id, title, is_exclusive, value
        FROM defs
        WHERE (q_param IS NULL OR q_param = '' OR
               title ILIKE '%' || q_param || '%' OR
               id ILIKE '%' || q_param || '%')
          AND (is_exclusive_param IS NULL OR is_exclusive = is_exclusive_param)
    )
    SELECT f.id, f.title, f.is_exclusive,
           coalesce(jsonb_agg(DISTINCT f.value ORDER BY f.value) FILTER (WHERE f.value IS NOT NULL), '[]'::jsonb) AS values
    FROM filtered f
    GROUP BY f.id, f.title, f.is_exclusive;
$$;

-- ---------------------------------------------------------------------------
-- p20_admin_option_list: GET /admin/product-options wrapper
-- Returns {product_options: [{id, title, is_exclusive, values}], count}
-- Supports q and is_exclusive query params via body JSONB envelope.
-- ---------------------------------------------------------------------------
CREATE FUNCTION shop.p20_api_admin_option_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE q_param text := body->>'q';
DECLARE is_exclusive_param boolean;
BEGIN
    IF body ? 'is_exclusive' THEN
        IF jsonb_typeof(body->'is_exclusive') <> 'boolean' THEN PERFORM shop.reject(400); END IF;
        is_exclusive_param := (body->>'is_exclusive')::boolean;
    END IF;
    RETURN (SELECT jsonb_build_object('product_options',
               coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'title', r.title,
                   'is_exclusive', r.is_exclusive, 'values', r.values) ORDER BY r.id), '[]'::jsonb),
               'count', count(*))
            FROM shop.p20_admin_option_rows(t, q_param, is_exclusive_param) r);
END;
$$;

-- ---------------------------------------------------------------------------
-- p20_admin_option_detail: GET /admin/product-options/:id wrapper
-- Returns {product_option: {id, title, is_exclusive, values, ranks}}
-- ---------------------------------------------------------------------------
CREATE FUNCTION shop.p20_api_admin_option_detail(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE result jsonb;
BEGIN
    IF body <> '{}'::jsonb THEN PERFORM shop.reject(404); END IF;
    SELECT jsonb_build_object('product_option',
           jsonb_build_object('id', r.id, 'title', r.title, 'is_exclusive', r.is_exclusive,
               'values', r.values, 'ranks',
               coalesce((SELECT jsonb_object_agg(v.value, v.rank)
                         FROM public.product_option_value v
                         WHERE v.option_id = (SELECT o.id FROM public.product_option o
                                              WHERE o.deleted_at IS NULL
                                                AND (o.metadata->>'tenant' = t OR
                                                     EXISTS (SELECT FROM public.product_product_option l
                                                             JOIN public.product p ON p.id = l.product_id
                                                             WHERE l.product_option_id = o.id AND l.deleted_at IS NULL
                                                               AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL))
                                                AND coalesce(o.metadata->>'external_id', o.title) = r.id)
                           AND v.deleted_at IS NULL AND v.rank IS NOT NULL), '{}'::jsonb)))
    INTO result
    FROM shop.p20_admin_option_rows(t) r
    WHERE r.id = rid;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

-- ---------------------------------------------------------------------------
-- p20_store_option_rows: returns {id, title, is_exclusive, values} for store
-- Filters to published products only (matching Medusa's publishedProductsContext).
-- ---------------------------------------------------------------------------
CREATE FUNCTION shop.p20_store_option_rows(t text, q_param text DEFAULT NULL, is_exclusive_param boolean DEFAULT NULL)
RETURNS TABLE (id text, title text, is_exclusive boolean, "values" jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH defs AS (
        SELECT o.id,
               coalesce(o.metadata->>'external_id', o.title) AS title,
               o.is_exclusive,
               v.value
        FROM public.product p
        JOIN public.product_product_option link ON link.product_id = p.id AND link.deleted_at IS NULL
        JOIN public.product_option o ON o.id = link.product_option_id AND o.deleted_at IS NULL
        LEFT JOIN public.product_product_option_value choice
          ON choice.product_product_option_id = link.id AND choice.deleted_at IS NULL
        LEFT JOIN public.product_option_value v
          ON v.id = choice.product_option_value_id AND v.option_id = o.id AND v.deleted_at IS NULL
        WHERE p.metadata->>'tenant' = t AND p.status = 'published' AND p.deleted_at IS NULL
    ), filtered AS (
        SELECT id, title, is_exclusive, value
        FROM defs
        WHERE (q_param IS NULL OR q_param = '' OR
               title ILIKE '%' || q_param || '%' OR
               id ILIKE '%' || q_param || '%')
          AND (is_exclusive_param IS NULL OR is_exclusive = is_exclusive_param)
    )
    SELECT f.id, f.title, f.is_exclusive,
           coalesce(jsonb_agg(DISTINCT f.value ORDER BY f.value) FILTER (WHERE f.value IS NOT NULL), '[]'::jsonb) AS values
    FROM filtered f
    GROUP BY f.id, f.title, f.is_exclusive;
$$;

-- ---------------------------------------------------------------------------
-- p20_api_store_option_list: GET /store/product-options wrapper
-- Returns {product_options: [{id, title, is_exclusive, values}], count}
-- Supports q and is_exclusive query params.
-- ---------------------------------------------------------------------------
CREATE FUNCTION shop.p20_api_store_option_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE q_param text := body->>'q';
DECLARE is_exclusive_param boolean;
BEGIN
    IF body ? 'is_exclusive' THEN
        IF jsonb_typeof(body->'is_exclusive') <> 'boolean' THEN PERFORM shop.reject(400); END IF;
        is_exclusive_param := (body->>'is_exclusive')::boolean;
    END IF;
    RETURN (SELECT jsonb_build_object('product_options',
               coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'title', r.title,
                   'is_exclusive', r.is_exclusive, 'values', r.values) ORDER BY r.id), '[]'::jsonb),
               'count', count(*))
            FROM shop.p20_store_option_rows(t, q_param, is_exclusive_param) r);
END;
$$;

-- ---------------------------------------------------------------------------
-- p20_api_store_option_detail: GET /store/product-options/:id wrapper
-- Returns {product_option: {id, title, is_exclusive, values}}
-- Locale translation remains PARTIAL -- would require translation module lookup.
-- ---------------------------------------------------------------------------
CREATE FUNCTION shop.p20_api_store_option_detail(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE result jsonb;
BEGIN
    IF body <> '{}'::jsonb THEN PERFORM shop.reject(404); END IF;
    SELECT jsonb_build_object('product_option',
           jsonb_build_object('id', r.id, 'title', r.title, 'is_exclusive', r.is_exclusive, 'values', r.values))
    INTO result
    FROM shop.p20_store_option_rows(t) r
    WHERE r.id = rid;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p20_admin_option_rows(text,text,boolean),
    shop.p20_api_admin_option_list(text,text,text,text,text,jsonb),
    shop.p20_api_admin_option_detail(text,text,text,text,text,jsonb),
    shop.p20_store_option_rows(text,text,boolean),
    shop.p20_api_store_option_list(text,text,text,text,text,jsonb),
    shop.p20_api_store_option_detail(text,text,text,text,text,jsonb) FROM PUBLIC;
