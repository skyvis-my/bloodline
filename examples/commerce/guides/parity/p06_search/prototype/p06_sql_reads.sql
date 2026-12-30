-- p06 Search engine read projections: admin search groups, index metadata, store search results.
-- All functions prefixed p06_ to avoid collision with existing shop.* implementations.
-- These are READ-only functions that project Medusa 2.25.6 response shapes from public tables.

-- ============================================================================
-- p06_admin_search_entity_config: Registry of fallback entities for graph search
-- Mirrors ADMIN_SEARCH_ENTITIES from Medusa's search-entities.ts
-- ============================================================================

CREATE FUNCTION shop.p06_admin_search_entity_config(name text)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE name
        WHEN 'order' THEN jsonb_build_object(
            'graph_entity', 'order',
            'fields', jsonb_build_array('id', 'display_id', 'email'),
            'filters', jsonb_build_object('is_draft_order', false),
            'transform_q', true
        )
        WHEN 'product' THEN jsonb_build_object(
            'graph_entity', 'product',
            'fields', jsonb_build_array('id', 'title', 'thumbnail')
        )
        WHEN 'product_variant' THEN jsonb_build_object(
            'graph_entity', 'product_variant',
            'fields', jsonb_build_array('id', 'title', 'sku', 'product_id')
        )
        WHEN 'product_category' THEN jsonb_build_object(
            'graph_entity', 'product_category',
            'fields', jsonb_build_array('id', 'name')
        )
        WHEN 'product_collection' THEN jsonb_build_object(
            'graph_entity', 'product_collection',
            'fields', jsonb_build_array('id', 'title')
        )
        WHEN 'customer' THEN jsonb_build_object(
            'graph_entity', 'customer',
            'fields', jsonb_build_array('id', 'email', 'first_name', 'last_name')
        )
        WHEN 'customer_group' THEN jsonb_build_object(
            'graph_entity', 'customer_group',
            'fields', jsonb_build_array('id', 'name')
        )
        WHEN 'inventory_item' THEN jsonb_build_object(
            'graph_entity', 'inventory_item',
            'fields', jsonb_build_array('id', 'title', 'sku')
        )
        WHEN 'promotion' THEN jsonb_build_object(
            'graph_entity', 'promotion',
            'fields', jsonb_build_array('id', 'code', 'status')
        )
        WHEN 'campaign' THEN jsonb_build_object(
            'graph_entity', 'campaign',
            'fields', jsonb_build_array('id', 'name')
        )
        WHEN 'price_list' THEN jsonb_build_object(
            'graph_entity', 'price_list',
            'fields', jsonb_build_array('id', 'title')
        )
        WHEN 'user' THEN jsonb_build_object(
            'graph_entity', 'user',
            'fields', jsonb_build_array('id', 'email', 'first_name', 'last_name')
        )
        WHEN 'region' THEN jsonb_build_object(
            'graph_entity', 'region',
            'fields', jsonb_build_array('id', 'name')
        )
        WHEN 'tax_region' THEN jsonb_build_object(
            'graph_entity', 'tax_region',
            'fields', jsonb_build_array('id', 'country_code', 'province_code')
        )
        WHEN 'return_reason' THEN jsonb_build_object(
            'graph_entity', 'return_reason',
            'fields', jsonb_build_array('id', 'label', 'value')
        )
        WHEN 'sales_channel' THEN jsonb_build_object(
            'graph_entity', 'sales_channel',
            'fields', jsonb_build_array('id', 'name')
        )
        WHEN 'product_type' THEN jsonb_build_object(
            'graph_entity', 'product_type',
            'fields', jsonb_build_array('id', 'value')
        )
        WHEN 'product_tag' THEN jsonb_build_object(
            'graph_entity', 'product_tag',
            'fields', jsonb_build_array('id', 'value')
        )
        WHEN 'stock_location' THEN jsonb_build_object(
            'graph_entity', 'stock_location',
            'fields', jsonb_build_array('id', 'name')
        )
        WHEN 'shipping_profile' THEN jsonb_build_object(
            'graph_entity', 'shipping_profile',
            'fields', jsonb_build_array('id', 'name')
        )
        WHEN 'publishable_api_key' THEN jsonb_build_object(
            'graph_entity', 'api_key',
            'fields', jsonb_build_array('id', 'title', 'redacted'),
            'filters', jsonb_build_object('type', 'publishable')
        )
        WHEN 'secret_api_key' THEN jsonb_build_object(
            'graph_entity', 'api_key',
            'fields', jsonb_build_array('id', 'title', 'redacted'),
            'filters', jsonb_build_object('type', 'secret')
        )
        ELSE NULL
    END;
$$;

-- ============================================================================
-- p06_admin_search_group_*: Individual entity group queries
-- Each function returns one SearchGroup: {entity, data, count, offset, limit}
-- ============================================================================

-- Order entity search group
CREATE FUNCTION shop.p06_admin_search_group_order(
    t text, q text, skip integer, take integer, selected_fields text[]
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    search_term text;
    result_data jsonb;
    result_count bigint;
BEGIN
    -- Transform q: strip leading # for order display_id searches
    IF q IS NOT NULL AND q <> '' THEN
        search_term := regexp_replace(q, '^#', '');
    ELSE
        search_term := NULL;
    END IF;

    WITH matching AS (
        SELECT o.id, o.display_id, o.email
        FROM public."order" o
        WHERE o.metadata->>'tenant' = t
          AND o.deleted_at IS NULL
          AND NOT o.is_draft_order
          AND (search_term IS NULL OR
               lower(concat_ws(' ', o.id, o.display_id::text, o.email)) LIKE
               '%' || lower(replace(replace(replace(search_term, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
        ORDER BY o.id
        OFFSET skip LIMIT take
    ),
    total AS (
        SELECT count(*) AS cnt
        FROM public."order" o
        WHERE o.metadata->>'tenant' = t
          AND o.deleted_at IS NULL
          AND NOT o.is_draft_order
          AND (search_term IS NULL OR
               lower(concat_ws(' ', o.id, o.display_id::text, o.email)) LIKE
               '%' || lower(replace(replace(replace(search_term, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
    )
    SELECT
        CASE
            WHEN selected_fields IS NOT NULL AND array_length(selected_fields, 1) > 0 THEN
                jsonb_agg(
                    (SELECT jsonb_object_agg(key, value)
                     FROM jsonb_each(jsonb_build_object('id', m.id, 'display_id', m.display_id, 'email', m.email))
                     WHERE key = ANY(selected_fields))
                )
            ELSE
                jsonb_agg(jsonb_build_object('id', m.id, 'display_id', m.display_id, 'email', m.email))
        END,
        t.cnt
    INTO result_data, result_count
    FROM matching m, total t;

    RETURN jsonb_build_object(
        'entity', 'order',
        'data', coalesce(result_data, '[]'::jsonb),
        'count', coalesce(result_count, 0),
        'offset', skip,
        'limit', take
    );
END;
$$;

-- Product entity search group
CREATE FUNCTION shop.p06_admin_search_group_product(
    t text, q text, skip integer, take integer, selected_fields text[]
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result_data jsonb;
    result_count bigint;
BEGIN
    WITH matching AS (
        SELECT p.id, p.title, p.thumbnail
        FROM public.product p
        WHERE p.metadata->>'tenant' = t
          AND p.deleted_at IS NULL
          AND (q IS NULL OR q = '' OR
               lower(concat_ws(' ', p.id, p.title)) LIKE
               '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
        ORDER BY p.id
        OFFSET skip LIMIT take
    ),
    total AS (
        SELECT count(*) AS cnt
        FROM public.product p
        WHERE p.metadata->>'tenant' = t
          AND p.deleted_at IS NULL
          AND (q IS NULL OR q = '' OR
               lower(concat_ws(' ', p.id, p.title)) LIKE
               '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
    )
    SELECT
        CASE
            WHEN selected_fields IS NOT NULL AND array_length(selected_fields, 1) > 0 THEN
                jsonb_agg(
                    (SELECT jsonb_object_agg(key, value)
                     FROM jsonb_each(jsonb_build_object('id', m.id, 'title', m.title, 'thumbnail', m.thumbnail))
                     WHERE key = ANY(selected_fields))
                )
            ELSE
                jsonb_agg(jsonb_build_object('id', m.id, 'title', m.title, 'thumbnail', m.thumbnail))
        END,
        t.cnt
    INTO result_data, result_count
    FROM matching m, total t;

    RETURN jsonb_build_object(
        'entity', 'product',
        'data', coalesce(result_data, '[]'::jsonb),
        'count', coalesce(result_count, 0),
        'offset', skip,
        'limit', take
    );
END;
$$;

-- Customer entity search group
CREATE FUNCTION shop.p06_admin_search_group_customer(
    t text, q text, skip integer, take integer, selected_fields text[]
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result_data jsonb;
    result_count bigint;
BEGIN
    WITH matching AS (
        SELECT c.id, c.email, c.first_name, c.last_name
        FROM public.customer c
        WHERE c.metadata->>'tenant' = t
          AND c.deleted_at IS NULL
          AND (q IS NULL OR q = '' OR
               lower(concat_ws(' ', c.id, c.email, c.first_name, c.last_name)) LIKE
               '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
        ORDER BY c.id
        OFFSET skip LIMIT take
    ),
    total AS (
        SELECT count(*) AS cnt
        FROM public.customer c
        WHERE c.metadata->>'tenant' = t
          AND c.deleted_at IS NULL
          AND (q IS NULL OR q = '' OR
               lower(concat_ws(' ', c.id, c.email, c.first_name, c.last_name)) LIKE
               '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
    )
    SELECT
        CASE
            WHEN selected_fields IS NOT NULL AND array_length(selected_fields, 1) > 0 THEN
                jsonb_agg(
                    (SELECT jsonb_object_agg(key, value)
                     FROM jsonb_each(jsonb_build_object('id', m.id, 'email', m.email, 'first_name', m.first_name, 'last_name', m.last_name))
                     WHERE key = ANY(selected_fields))
                )
            ELSE
                jsonb_agg(jsonb_build_object('id', m.id, 'email', m.email, 'first_name', m.first_name, 'last_name', m.last_name))
        END,
        t.cnt
    INTO result_data, result_count
    FROM matching m, total t;

    RETURN jsonb_build_object(
        'entity', 'customer',
        'data', coalesce(result_data, '[]'::jsonb),
        'count', coalesce(result_count, 0),
        'offset', skip,
        'limit', take
    );
END;
$$;

-- Region entity search group
CREATE FUNCTION shop.p06_admin_search_group_region(
    t text, q text, skip integer, take integer, selected_fields text[]
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result_data jsonb;
    result_count bigint;
BEGIN
    WITH matching AS (
        SELECT r.id, r.name
        FROM public.region r
        WHERE r.deleted_at IS NULL
          AND (q IS NULL OR q = '' OR
               lower(concat_ws(' ', r.id, r.name)) LIKE
               '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
        ORDER BY r.id
        OFFSET skip LIMIT take
    ),
    total AS (
        SELECT count(*) AS cnt
        FROM public.region r
        WHERE r.deleted_at IS NULL
          AND (q IS NULL OR q = '' OR
               lower(concat_ws(' ', r.id, r.name)) LIKE
               '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
    )
    SELECT
        CASE
            WHEN selected_fields IS NOT NULL AND array_length(selected_fields, 1) > 0 THEN
                jsonb_agg(
                    (SELECT jsonb_object_agg(key, value)
                     FROM jsonb_each(jsonb_build_object('id', m.id, 'name', m.name))
                     WHERE key = ANY(selected_fields))
                )
            ELSE
                jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name))
        END,
        t.cnt
    INTO result_data, result_count
    FROM matching m, total t;

    RETURN jsonb_build_object(
        'entity', 'region',
        'data', coalesce(result_data, '[]'::jsonb),
        'count', coalesce(result_count, 0),
        'offset', skip,
        'limit', take
    );
END;
$$;

-- Return reason entity search group
CREATE FUNCTION shop.p06_admin_search_group_return_reason(
    t text, q text, skip integer, take integer, selected_fields text[]
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result_data jsonb;
    result_count bigint;
BEGIN
    WITH matching AS (
        SELECT rr.id, rr.label, rr.value
        FROM public.return_reason rr
        WHERE rr.deleted_at IS NULL
          AND (q IS NULL OR q = '' OR
               lower(concat_ws(' ', rr.id, rr.label, rr.value)) LIKE
               '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
        ORDER BY rr.id
        OFFSET skip LIMIT take
    ),
    total AS (
        SELECT count(*) AS cnt
        FROM public.return_reason rr
        WHERE rr.deleted_at IS NULL
          AND (q IS NULL OR q = '' OR
               lower(concat_ws(' ', rr.id, rr.label, rr.value)) LIKE
               '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
    )
    SELECT
        CASE
            WHEN selected_fields IS NOT NULL AND array_length(selected_fields, 1) > 0 THEN
                jsonb_agg(
                    (SELECT jsonb_object_agg(key, value)
                     FROM jsonb_each(jsonb_build_object('id', m.id, 'label', m.label, 'value', m.value))
                     WHERE key = ANY(selected_fields))
                )
            ELSE
                jsonb_agg(jsonb_build_object('id', m.id, 'label', m.label, 'value', m.value))
        END,
        t.cnt
    INTO result_data, result_count
    FROM matching m, total t;

    RETURN jsonb_build_object(
        'entity', 'return_reason',
        'data', coalesce(result_data, '[]'::jsonb),
        'count', coalesce(result_count, 0),
        'offset', skip,
        'limit', take
    );
END;
$$;

-- Price list entity search group
CREATE FUNCTION shop.p06_admin_search_group_price_list(
    t text, q text, skip integer, take integer, selected_fields text[]
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result_data jsonb;
    result_count bigint;
BEGIN
    WITH matching AS (
        SELECT pl.id, pl.title
        FROM public.price_list pl
        WHERE pl.metadata->>'tenant' = t
          AND pl.deleted_at IS NULL
          AND (q IS NULL OR q = '' OR
               lower(concat_ws(' ', pl.id, pl.title)) LIKE
               '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
        ORDER BY pl.id
        OFFSET skip LIMIT take
    ),
    total AS (
        SELECT count(*) AS cnt
        FROM public.price_list pl
        WHERE pl.metadata->>'tenant' = t
          AND pl.deleted_at IS NULL
          AND (q IS NULL OR q = '' OR
               lower(concat_ws(' ', pl.id, pl.title)) LIKE
               '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
    )
    SELECT
        CASE
            WHEN selected_fields IS NOT NULL AND array_length(selected_fields, 1) > 0 THEN
                jsonb_agg(
                    (SELECT jsonb_object_agg(key, value)
                     FROM jsonb_each(jsonb_build_object('id', m.id, 'title', m.title))
                     WHERE key = ANY(selected_fields))
                )
            ELSE
                jsonb_agg(jsonb_build_object('id', m.id, 'title', m.title))
        END,
        t.cnt
    INTO result_data, result_count
    FROM matching m, total t;

    RETURN jsonb_build_object(
        'entity', 'price_list',
        'data', coalesce(result_data, '[]'::jsonb),
        'count', coalesce(result_count, 0),
        'offset', skip,
        'limit', take
    );
END;
$$;

-- API key entity search group (covers both publishable and secret)
CREATE FUNCTION shop.p06_admin_search_group_api_key(
    t text, q text, skip integer, take integer, selected_fields text[], key_type text
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    tenant_prefix text := shop.pid(t, '');
    result_data jsonb;
    result_count bigint;
BEGIN
    WITH matching AS (
        SELECT right(ak.id, 35) AS id, ak.title, ak.redacted
        FROM public.api_key ak
        WHERE starts_with(ak.id, tenant_prefix)
          AND char_length(ak.id) = char_length(tenant_prefix) + 35
          AND right(ak.id, 35) COLLATE "C" ~ '^pk_[0-9a-f]{32}$'
          AND ak.type = key_type
          AND ak.deleted_at IS NULL
          AND (q IS NULL OR q = '' OR
               lower(concat_ws(' ', right(ak.id, 35), ak.title, ak.redacted)) LIKE
               '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
        ORDER BY ak.id
        OFFSET skip LIMIT take
    ),
    total AS (
        SELECT count(*) AS cnt
        FROM public.api_key ak
        WHERE starts_with(ak.id, tenant_prefix)
          AND char_length(ak.id) = char_length(tenant_prefix) + 35
          AND right(ak.id, 35) COLLATE "C" ~ '^pk_[0-9a-f]{32}$'
          AND ak.type = key_type
          AND ak.deleted_at IS NULL
          AND (q IS NULL OR q = '' OR
               lower(concat_ws(' ', right(ak.id, 35), ak.title, ak.redacted)) LIKE
               '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
    )
    SELECT
        CASE
            WHEN selected_fields IS NOT NULL AND array_length(selected_fields, 1) > 0 THEN
                jsonb_agg(
                    (SELECT jsonb_object_agg(key, value)
                     FROM jsonb_each(jsonb_build_object('id', m.id, 'title', m.title, 'redacted', m.redacted))
                     WHERE key = ANY(selected_fields))
                )
            ELSE
                jsonb_agg(jsonb_build_object('id', m.id, 'title', m.title, 'redacted', m.redacted))
        END,
        t.cnt
    INTO result_data, result_count
    FROM matching m, total t;

    RETURN jsonb_build_object(
        'entity', CASE WHEN key_type = 'publishable' THEN 'publishable_api_key' ELSE 'secret_api_key' END,
        'data', coalesce(result_data, '[]'::jsonb),
        'count', coalesce(result_count, 0),
        'offset', skip,
        'limit', take
    );
END;
$$;

-- Generic dispatcher for any registered entity
CREATE FUNCTION shop.p06_admin_search_group_dispatch(
    t text, entity_name text, q text, skip integer, take integer, selected_fields text[]
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    config jsonb;
    transform_q boolean;
    search_term text;
BEGIN
    config := shop.p06_admin_search_entity_config(entity_name);
    IF config IS NULL THEN
        RETURN NULL;
    END IF;

    -- Apply q transformation if configured
    transform_q := coalesce((config->>'transform_q')::boolean, false);
    IF q IS NOT NULL AND transform_q THEN
        search_term := regexp_replace(q, '^#', '');
    ELSE
        search_term := q;
    END IF;

    -- Dispatch to specific entity handler
    CASE entity_name
        WHEN 'order' THEN
            RETURN shop.p06_admin_search_group_order(t, search_term, skip, take, selected_fields);
        WHEN 'product' THEN
            RETURN shop.p06_admin_search_group_product(t, search_term, skip, take, selected_fields);
        WHEN 'customer' THEN
            RETURN shop.p06_admin_search_group_customer(t, search_term, skip, take, selected_fields);
        WHEN 'region' THEN
            RETURN shop.p06_admin_search_group_region(t, search_term, skip, take, selected_fields);
        WHEN 'return_reason' THEN
            RETURN shop.p06_admin_search_group_return_reason(t, search_term, skip, take, selected_fields);
        WHEN 'price_list' THEN
            RETURN shop.p06_admin_search_group_price_list(t, search_term, skip, take, selected_fields);
        WHEN 'publishable_api_key' THEN
            RETURN shop.p06_admin_search_group_api_key(t, search_term, skip, take, selected_fields, 'publishable');
        WHEN 'secret_api_key' THEN
            RETURN shop.p06_admin_search_group_api_key(t, search_term, skip, take, selected_fields, 'secret');
        -- Additional entities can be added here as needed
        ELSE
            -- For unimplemented entities, return empty group
            RETURN jsonb_build_object(
                'entity', entity_name,
                'data', '[]'::jsonb,
                'count', 0,
                'offset', skip,
                'limit', take
            );
    END CASE;
END;
$$;

-- ============================================================================
-- p06_api_get_search: GET /admin/search main entry point
-- Returns {results: [{entity, data, count, offset, limit}]}
-- Supports: entity selection, per-entity pagination, field selection, empty groups
-- ============================================================================

CREATE FUNCTION shop.p06_api_get_search(
    t text,
    who text,
    rid text,
    sub_id text,
    third_id text,
    body jsonb
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    q text := body->>'q';
    entity_param text[];
    skip integer := 0;
    take integer := 20;
    entities text[];
    results jsonb[];
    i integer;
    entity_name text;
    group_result jsonb;
BEGIN
    -- Validate body structure
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate q if present
    IF body ? 'q' THEN
        IF jsonb_typeof(body->'q') IS DISTINCT FROM 'string'
           OR octet_length(q) NOT BETWEEN 1 AND 64
           OR q <> btrim(q)
           OR q COLLATE "C" ~ '[[:cntrl:]]' THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- Parse entity parameter (comma-separated or array)
    IF body ? 'entity' THEN
        IF jsonb_typeof(body->'entity') = 'array' THEN
            entity_param := ARRAY(SELECT jsonb_array_elements_text(body->'entity'));
        ELSIF jsonb_typeof(body->'entity') = 'string' THEN
            entity_param := string_to_array(body->>'entity', ',');
            -- Trim whitespace from each element
            FOR i IN 1..array_length(entity_param, 1) LOOP
                entity_param[i] := btrim(entity_param[i]);
            END LOOP;
        ELSE
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- Parse pagination
    IF body ? 'limit' THEN
        IF jsonb_typeof(body->'limit') NOT IN ('number', 'string') THEN
            PERFORM shop.reject(400);
        END IF;
        BEGIN
            take := (body->>'limit')::integer;
        EXCEPTION WHEN others THEN
            PERFORM shop.reject(400);
        END;
        IF take < 1 OR take > 100 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    IF body ? 'offset' THEN
        IF jsonb_typeof(body->'offset') NOT IN ('number', 'string') THEN
            PERFORM shop.reject(400);
        END IF;
        BEGIN
            skip := (body->>'offset')::integer;
        EXCEPTION WHEN others THEN
            PERFORM shop.reject(400);
        END;
        IF skip < 0 OR skip > 1000000 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- Determine entities to search
    IF entity_param IS NOT NULL AND array_length(entity_param, 1) > 0 THEN
        -- Validate each requested entity exists in registry
        FOR i IN 1..array_length(entity_param, 1) LOOP
            IF shop.p06_admin_search_entity_config(entity_param[i]) IS NULL THEN
                PERFORM shop.reject(404);
            END IF;
        END LOOP;
        entities := entity_param;
    ELSE
        -- Default: core entities only (matching Medusa's common defaults)
        entities := ARRAY['order', 'product', 'customer'];
    END IF;

    -- Build result groups in request order, preserving empty groups
    results := ARRAY[]::jsonb[];
    FOR i IN 1..array_length(entities, 1) LOOP
        entity_name := entities[i];
        group_result := shop.p06_admin_search_group_dispatch(t, entity_name, q, skip, take, NULL);
        IF group_result IS NOT NULL THEN
            results := array_append(results, group_result);
        END IF;
    END LOOP;

    RETURN jsonb_build_object('results', coalesce(array_to_json(results)::jsonb, '[]'::jsonb));
END;
$$;

-- ============================================================================
-- p06_api_get_search_indexes: GET /admin/search-indexes
-- Returns {enabled: true, search_indexes: [{name, entity, status, last_synced_at, fields}]}
-- ============================================================================

CREATE FUNCTION shop.p06_api_get_search_indexes(
    t text,
    who text,
    rid text,
    sub_id text,
    third_id text,
    body jsonb
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    indexes jsonb[];
    index_record RECORD;
    plan jsonb;
    fields_array jsonb;
    short_name text;
    prefix text := 'bloodline:' || length(t)::text || ':' || t || ':';
BEGIN
    IF body <> '{}'::jsonb THEN
        PERFORM shop.reject(404);
    END IF;

    indexes := ARRAY[]::jsonb[];

    -- Query registered search indexes
    FOR index_record IN
        SELECT si.id, si.name, si.active_version, si.updated_at
        FROM public.search_index si
        WHERE si.deleted_at IS NULL
        ORDER BY si.name
    LOOP
        -- Extract short name by removing tenant prefix
        short_name := replace(index_record.name, prefix, '');

        -- Get version and plan info
        SELECT s.plan INTO plan
        FROM public.search_index_version v
        LEFT JOIN public.search_postgres_index s ON s.name = index_record.name
        WHERE v.search_index_id = index_record.id
          AND v.version = index_record.active_version
          AND v.deleted_at IS NULL
        LIMIT 1;

        -- Extract fields from plan
        IF plan IS NOT NULL AND plan ? 'fields' THEN
            fields_array := (
                SELECT jsonb_agg(
                    jsonb_build_object(
                        'name', f,
                        'type', 'text',
                        'searchable', true,
                        'sortable', true
                    )
                )
                FROM jsonb_array_elements_text(plan->'fields') AS f
            );
        ELSE
            fields_array := '[]'::jsonb;
        END IF;

        indexes := array_append(indexes, jsonb_build_object(
            'name', short_name,
            'entity', 'product',
            'status', CASE WHEN index_record.active_version > 0 THEN 'ready' ELSE 'pending' END,
            'last_synced_at', index_record.updated_at,
            'fields', fields_array
        ));
    END LOOP;

    RETURN jsonb_build_object(
        'search_indexes', coalesce(array_to_json(indexes)::jsonb, '[]'::jsonb),
        'enabled', true
    );
END;
$$;

-- ============================================================================
-- p06_api_get_index_details: GET /admin/index/details (deprecated Index Module)
-- Returns {metadata: [{id, entity, status, fields, updated_at, last_synced_key}]}
-- ============================================================================

CREATE FUNCTION shop.p06_api_get_index_details(
    t text,
    who text,
    rid text,
    sub_id text,
    third_id text,
    body jsonb
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    metadata jsonb;
BEGIN
    IF body <> '{}'::jsonb THEN
        PERFORM shop.reject(404);
    END IF;

    -- The deprecated Index Module uses index_metadata table
    -- Return empty if table doesn't exist
    BEGIN
        SELECT coalesce(jsonb_agg(
            jsonb_build_object(
                'id', im.id,
                'entity', im.entity,
                'status', im.status,
                'fields', im.fields,
                'updated_at', im.updated_at,
                'last_synced_key', im.last_synced_key
            )
        ), '[]'::jsonb)
        INTO metadata
        FROM public.index_metadata im
        WHERE im.deleted_at IS NULL
        ORDER BY im.entity;
    EXCEPTION WHEN undefined_table THEN
        metadata := '[]'::jsonb;
    END;

    RETURN jsonb_build_object('metadata', metadata);
END;
$$;

-- ============================================================================
-- p06_store_search_query: Single store search query execution
-- Returns {hits: [{id, document}], metadata: {count, skip, take}, facets?}
-- Implements sales channel scoping, published-only filter, field validation
-- ============================================================================

CREATE FUNCTION shop.p06_store_search_query(
    t text,
    publishable_key_id text,
    entity text,
    filters jsonb,
    fields text[],
    pagination jsonb,
    search_options jsonb
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    skip integer := 0;
    take integer := 20;
    order_field text;
    order_direction text := 'ASC';
    q text;
    handle_filter text;
    sc_ids text[];
    hits jsonb;
    hit_count bigint;
    facets_result jsonb;
    retrievable_fields constant text[] := ARRAY['id', 'title', 'handle', 'status', 'sales_channel_ids', 'thumbnail'];
    unknown_fields text[];
BEGIN
    -- Only product entity is opted into store search
    IF entity <> 'product' THEN
        PERFORM shop.reject(404);
    END IF;

    -- Validate fields against retrievable set
    IF fields IS NOT NULL AND array_length(fields, 1) > 0 THEN
        SELECT array_agg(f) INTO unknown_fields
        FROM unnest(fields) AS f
        WHERE f <> ALL(retrievable_fields);

        IF unknown_fields IS NOT NULL AND array_length(unknown_fields, 1) > 0 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- Parse pagination
    IF pagination IS NOT NULL THEN
        IF pagination ? 'skip' THEN
            skip := (pagination->>'skip')::integer;
        END IF;
        IF pagination ? 'take' THEN
            take := (pagination->>'take')::integer;
            IF take < 1 OR take > 100 THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;
        IF pagination ? 'order' AND jsonb_typeof(pagination->'order') = 'object' THEN
            -- Order is an object like {"title": "ASC"}
            order_field := (SELECT key FROM jsonb_each(pagination->'order') LIMIT 1);
            order_direction := upper((pagination->'order'->>order_field)::text);
            IF order_direction NOT IN ('ASC', 'DESC') THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;
    END IF;

    -- Extract filters
    IF filters ? 'q' THEN
        q := filters->>'q';
    END IF;
    IF filters ? 'handle' THEN
        handle_filter := filters->>'handle';
    END IF;

    -- Get sales channels for the publishable key
    IF publishable_key_id IS NOT NULL THEN
        SELECT array_agg(binding.sales_channel_id)
        INTO sc_ids
        FROM public.publishable_api_key_sales_channel binding
        WHERE binding.publishable_key_id = publishable_key_id
          AND binding.deleted_at IS NULL;
    END IF;

    -- Require at least one sales channel
    IF sc_ids IS NULL OR array_length(sc_ids, 1) = 0 THEN
        PERFORM shop.reject(400);
    END IF;

    -- Execute the product search with sales channel and status scoping
    WITH filtered_products AS (
        SELECT
            p.id,
            p.title,
            p.handle,
            p.status,
            p.thumbnail,
            (SELECT array_agg(DISTINCT psc.sales_channel_id ORDER BY psc.sales_channel_id)
             FROM public.product_sales_channel psc
             WHERE psc.product_id = p.id AND psc.deleted_at IS NULL) AS product_sc_ids
        FROM public.product p
        WHERE p.metadata->>'tenant' = t
          AND p.deleted_at IS NULL
          AND p.status = 'published'
          AND EXISTS (
              SELECT 1 FROM public.product_sales_channel psc
              WHERE psc.product_id = p.id
                AND psc.sales_channel_id = ANY(sc_ids)
                AND psc.deleted_at IS NULL
          )
          -- Apply q filter
          AND (q IS NULL OR q = '' OR
               lower(concat_ws(' ', p.id, p.title, p.handle)) LIKE
               '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
          -- Apply handle filter
          AND (handle_filter IS NULL OR p.handle = handle_filter)
        ORDER BY
            CASE WHEN order_field = 'title' AND order_direction = 'ASC' THEN p.title END ASC NULLS LAST,
            CASE WHEN order_field = 'title' AND order_direction = 'DESC' THEN p.title END DESC NULLS LAST,
            p.id
        OFFSET skip LIMIT take
    ),
    total AS (
        SELECT count(*) AS cnt
        FROM public.product p
        WHERE p.metadata->>'tenant' = t
          AND p.deleted_at IS NULL
          AND p.status = 'published'
          AND EXISTS (
              SELECT 1 FROM public.product_sales_channel psc
              WHERE psc.product_id = p.id
                AND psc.sales_channel_id = ANY(sc_ids)
                AND psc.deleted_at IS NULL
          )
          AND (q IS NULL OR q = '' OR
               lower(concat_ws(' ', p.id, p.title, p.handle)) LIKE
               '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
          AND (handle_filter IS NULL OR p.handle = handle_filter)
    )
    SELECT
        jsonb_agg(
            jsonb_build_object(
                'id', fp.id,
                'document',
                CASE
                    WHEN fields IS NOT NULL AND array_length(fields, 1) > 0 THEN
                        (SELECT jsonb_object_agg(key, value)
                         FROM jsonb_each(jsonb_build_object(
                             'id', fp.id, 'title', fp.title, 'handle', fp.handle,
                             'status', fp.status, 'sales_channel_ids', fp.product_sc_ids,
                             'thumbnail', fp.thumbnail
                         ))
                         WHERE key = ANY(fields))
                    ELSE
                        jsonb_build_object(
                            'id', fp.id, 'title', fp.title, 'handle', fp.handle,
                            'status', fp.status, 'sales_channel_ids', fp.product_sc_ids,
                            'thumbnail', fp.thumbnail
                        )
                END
            )
        ),
        t.cnt
    INTO hits, hit_count
    FROM filtered_products fp, total t;

    -- Compute facets if requested
    IF search_options IS NOT NULL AND search_options ? 'facets' THEN
        facets_result := (
            SELECT jsonb_object_agg(
                facet_def->>'field',
                jsonb_build_object(
                    'type', facet_def->>'type',
                    'values', (
                        SELECT jsonb_agg(jsonb_build_object('value', val, 'count', cnt))
                        FROM (
                            SELECT p.status AS val, count(*) AS cnt
                            FROM public.product p
                            WHERE p.metadata->>'tenant' = t
                              AND p.deleted_at IS NULL
                              AND p.status = 'published'
                              AND EXISTS (
                                  SELECT 1 FROM public.product_sales_channel psc
                                  WHERE psc.product_id = p.id
                                    AND psc.sales_channel_id = ANY(sc_ids)
                                    AND psc.deleted_at IS NULL
                              )
                              AND (q IS NULL OR q = '' OR
                                   lower(concat_ws(' ', p.id, p.title, p.handle)) LIKE
                                   '%' || lower(replace(replace(replace(q, '!', '!!'), '%', '!%'), '_', '!_')) || '%' ESCAPE '!')
                              AND (handle_filter IS NULL OR p.handle = handle_filter)
                            GROUP BY p.status
                        ) sub
                    )
                )
            )
            FROM jsonb_array_elements(search_options->'facets') AS facet_def
        );
    END IF;

    RETURN jsonb_build_object(
        'hits', coalesce(hits, '[]'::jsonb),
        'metadata', jsonb_build_object('count', coalesce(hit_count, 0), 'skip', skip, 'take', take),
        'facets', facets_result
    );
END;
$$;

-- ============================================================================
-- p06_api_store_search: POST /store/search main entry point
-- Handles batch queries: {queries: [...]} or single query form
-- Returns {results: [{hits, metadata, facets?}]}
-- ============================================================================

CREATE FUNCTION shop.p06_api_store_search(
    t text,
    who text,
    rid text,
    sub_id text,
    third_id text,
    body jsonb,
    publishable_key_id text
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    queries jsonb;
    num_queries integer;
    results jsonb[];
    i integer;
    single_query jsonb;
    entity text;
    filters jsonb;
    fields text[];
    pagination jsonb;
    search_options jsonb;
    result jsonb;
BEGIN
    -- Validate body structure
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Determine if batch or single query
    IF body ? 'queries' THEN
        IF jsonb_typeof(body->'queries') <> 'array' THEN
            PERFORM shop.reject(400);
        END IF;
        queries := body->'queries';
        num_queries := jsonb_array_length(queries);
        IF num_queries < 1 OR num_queries > 20 THEN
            PERFORM shop.reject(400);
        END IF;
    ELSE
        -- Single query form
        queries := jsonb_build_array(body);
        num_queries := 1;
    END IF;

    -- Process each query in order
    results := ARRAY[]::jsonb[];
    FOR i IN 0..num_queries-1 LOOP
        single_query := queries->i;

        -- Extract required entity
        entity := single_query->>'entity';
        IF entity IS NULL THEN
            PERFORM shop.reject(400);
        END IF;

        -- Extract optional parameters
        filters := coalesce(single_query->'filters', '{}'::jsonb);

        -- Parse fields array
        IF single_query ? 'fields' AND jsonb_typeof(single_query->'fields') = 'array' THEN
            fields := ARRAY(SELECT jsonb_array_elements_text(single_query->'fields'));
        END IF;

        pagination := single_query->'pagination';
        search_options := single_query->'search_options';

        -- Check for disallowed provider_options
        IF single_query ? 'search_options' AND (single_query->'search_options') ? 'provider_options' THEN
            PERFORM shop.reject(400);
        END IF;

        -- Execute the search query
        result := shop.p06_store_search_query(t, publishable_key_id, entity, filters, fields, pagination, search_options);
        results := array_append(results, result);
    END LOOP;

    RETURN jsonb_build_object('results', array_to_json(results)::jsonb);
END;
$$;

-- Grant execute permissions to shop role
REVOKE EXECUTE ON FUNCTION
    shop.p06_admin_search_entity_config(text),
    shop.p06_admin_search_group_order(text,text,integer,integer,text[]),
    shop.p06_admin_search_group_product(text,text,integer,integer,text[]),
    shop.p06_admin_search_group_customer(text,text,integer,integer,text[]),
    shop.p06_admin_search_group_region(text,text,integer,integer,text[]),
    shop.p06_admin_search_group_return_reason(text,text,integer,integer,text[]),
    shop.p06_admin_search_group_price_list(text,text,integer,integer,text[]),
    shop.p06_admin_search_group_api_key(text,text,integer,integer,text[],text),
    shop.p06_admin_search_group_dispatch(text,text,text,integer,integer,text[]),
    shop.p06_api_get_search(text,text,text,text,text,jsonb),
    shop.p06_api_get_search_indexes(text,text,text,text,text,jsonb),
    shop.p06_api_get_index_details(text,text,text,text,text,jsonb),
    shop.p06_store_search_query(text,text,text,jsonb,text[],jsonb,jsonb),
    shop.p06_api_store_search(text,text,text,text,text,jsonb,text)
FROM PUBLIC;
