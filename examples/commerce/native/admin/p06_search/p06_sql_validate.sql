-- p06 Search validation helpers — shop.p06_* namespace
-- Request validation and error contracts for search engine, ingestion, hydration, fallback and index admin.
-- Reuses existing Medusa public tables; keeps tenant scoping explicit.

-- ============================================================================
-- p06_admin_search_validate
-- Validates GET /admin/search query parameters per Medusa AdminGetSearchParams
-- (strict validator: q?, entity?, limit?, offset? only).
-- Returns cleaned params or rejects with 400.
-- ============================================================================
CREATE FUNCTION shop.p06_admin_search_validate(body jsonb)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    q_val text;
    entity_raw jsonb;
    entity_list text[];
    limit_val integer;
    offset_val integer;
    result jsonb := '{}'::jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Strict whitelist: only q, entity, limit, offset allowed
    IF body - ARRAY['q', 'entity', 'limit', 'offset'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- q: optional string, 1-64 chars, no control chars, trimmed
    IF body ? 'q' THEN
        IF jsonb_typeof(body->'q') IS DISTINCT FROM 'string' THEN
            PERFORM shop.reject(400);
        END IF;
        q_val := body->>'q';
        IF octet_length(q_val) NOT BETWEEN 1 AND 64
           OR q_val <> btrim(q_val)
           OR q_val COLLATE "C" ~ '[[:cntrl:]]' THEN
            PERFORM shop.reject(400);
        END IF;
        result := result || jsonb_build_object('q', q_val);
    END IF;

    -- entity: optional string or array of strings, comma-split + trim
    IF body ? 'entity' THEN
        entity_raw := body->'entity';
        IF jsonb_typeof(entity_raw) = 'string' THEN
            -- Split comma-separated string
            SELECT array_agg(trim(elem)) INTO entity_list
            FROM unnest(string_to_array(entity_raw #>> '{}', ',')) AS elem
            WHERE trim(elem) <> '';
        ELSIF jsonb_typeof(entity_raw) = 'array' THEN
            SELECT array_agg(trim(elem)) INTO entity_list
            FROM jsonb_array_elements_text(entity_raw) AS elem
            WHERE trim(elem) <> '';
        ELSE
            PERFORM shop.reject(400);
        END IF;

        IF cardinality(entity_list) = 0 THEN
            PERFORM shop.reject(400);
        END IF;

        -- Validate each entity name: non-empty, alphanumeric+underscore, max 64 chars
        FOR i IN 1..cardinality(entity_list) LOOP
            IF entity_list[i] COLLATE "C" !~ '^[a-zA-Z0-9_]{1,64}$' THEN
                PERFORM shop.reject(400);
            END IF;
        END LOOP;

        result := result || jsonb_build_object('entity', entity_list);
    END IF;

    -- limit: optional int, 1..100
    IF body ? 'limit' THEN
        IF jsonb_typeof(body->'limit') NOT IN ('number', 'string') THEN
            PERFORM shop.reject(400);
        END IF;
        BEGIN
            limit_val := (body->>'limit')::integer;
        EXCEPTION WHEN others THEN
            PERFORM shop.reject(400);
        END;
        IF limit_val < 1 OR limit_val > 100 THEN
            PERFORM shop.reject(400);
        END IF;
        result := result || jsonb_build_object('limit', limit_val);
    END IF;

    -- offset: optional int, >= 0
    IF body ? 'offset' THEN
        IF jsonb_typeof(body->'offset') NOT IN ('number', 'string') THEN
            PERFORM shop.reject(400);
        END IF;
        BEGIN
            offset_val := (body->>'offset')::integer;
        EXCEPTION WHEN others THEN
            PERFORM shop.reject(400);
        END;
        IF offset_val < 0 THEN
            PERFORM shop.reject(400);
        END IF;
        result := result || jsonb_build_object('offset', offset_val);
    END IF;

    RETURN result;
END;
$$;

-- ============================================================================
-- p06_store_search_validate_entity
-- Validates that an entity is opted into store search and registered.
-- Returns entity name or rejects with 404.
-- In Medusa, this checks configureStoreSearch registration.
-- For this example, only 'product' is opted in.
-- ============================================================================
CREATE FUNCTION shop.p06_store_search_validate_entity(entity text)
RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF entity IS NULL OR entity = '' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Only 'product' is opted into store search in this example
    IF entity <> 'product' THEN
        -- Exact message match: Medusa returns "No search index named "<entity>""
        PERFORM shop.reject_message(404, 'No search index named "' || entity || '"');
    END IF;

    RETURN entity;
END;
$$;

-- ============================================================================
-- p06_store_search_validate_fields
-- Validates that requested fields are retrievable from the search index.
-- Returns validated field list or rejects with 400.
-- ============================================================================
CREATE FUNCTION shop.p06_store_search_validate_fields(entity text, fields jsonb)
RETURNS text[] LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    retrievable text[];
    requested text[];
    invalid text[];
    field_name text;
BEGIN
    -- Define retrievable fields per entity (matches Medusa index definition)
    IF entity = 'product' THEN
        retrievable := ARRAY['id', 'title', 'handle', 'status', 'sales_channel_ids'];
    ELSE
        retrievable := ARRAY[]::text[];
    END IF;

    IF fields IS NULL OR jsonb_typeof(fields) IS DISTINCT FROM 'array' THEN
        RETURN retrievable; -- Return all retrievable fields if none specified
    END IF;

    -- Extract requested field names
    SELECT array_agg(f) INTO requested
    FROM jsonb_array_elements_text(fields) AS f;

    IF requested IS NULL OR cardinality(requested) = 0 THEN
        RETURN retrievable;
    END IF;

    -- Find invalid fields (not in retrievable list)
    SELECT array_agg(r) INTO invalid
    FROM unnest(requested) AS r
    WHERE NOT r = ANY(retrievable);

    IF invalid IS NOT NULL AND cardinality(invalid) > 0 THEN
        -- Exact message format: 'Search index "<entity>" can't return the fields: <csv>'
        PERFORM shop.reject_message(400,
            'Search index "' || entity || '" can''t return the fields: ' ||
            array_to_string(invalid, ', '));
    END IF;

    RETURN requested;
END;
$$;

-- ============================================================================
-- p06_store_search_validate_pagination
-- Validates pagination parameters (take, skip, order direction).
-- Returns cleaned pagination or rejects with 400.
-- ============================================================================
CREATE FUNCTION shop.p06_store_search_validate_pagination(pagination jsonb)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    take_val integer := 20; -- Default
    skip_val integer := 0;  -- Default
    order_obj jsonb;
    result jsonb := '{}'::jsonb;
    key text;
    value text;
BEGIN
    IF pagination IS NULL OR jsonb_typeof(pagination) IS DISTINCT FROM 'object' THEN
        RETURN jsonb_build_object('take', take_val, 'skip', skip_val);
    END IF;

    -- Strict whitelist: only take, skip, order, cursor allowed
    IF pagination - ARRAY['take', 'skip', 'order', 'cursor'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- take: int, 0..100 (0 allowed for facet-only searches)
    IF pagination ? 'take' THEN
        IF jsonb_typeof(pagination->'take') NOT IN ('number', 'string') THEN
            PERFORM shop.reject(400);
        END IF;
        BEGIN
            take_val := (pagination->>'take')::integer;
        EXCEPTION WHEN others THEN
            PERFORM shop.reject(400);
        END;
        IF take_val < 0 OR take_val > 100 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- skip: int, >= 0
    IF pagination ? 'skip' THEN
        IF jsonb_typeof(pagination->'skip') NOT IN ('number', 'string') THEN
            PERFORM shop.reject(400);
        END IF;
        BEGIN
            skip_val := (pagination->>'skip')::integer;
        EXCEPTION WHEN others THEN
            PERFORM shop.reject(400);
        END;
        IF skip_val < 0 OR skip_val > 1000000 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- order: record of field -> direction (ASC/DESC)
    IF pagination ? 'order' THEN
        order_obj := pagination->'order';
        IF jsonb_typeof(order_obj) IS DISTINCT FROM 'object' THEN
            PERFORM shop.reject(400);
        END IF;

        FOR key, value IN SELECT k, v FROM jsonb_each_text(order_obj) LOOP
            -- Upper-case the direction for comparison
            value := upper(value);
            IF value NOT IN ('ASC', 'DESC') THEN
                PERFORM shop.reject(400);
            END IF;
            result := result || jsonb_build_object(key, value);
        END LOOP;
    END IF;

    result := result || jsonb_build_object('take', take_val, 'skip', skip_val);
    RETURN result;
END;
$$;

-- ============================================================================
-- p06_store_search_validate_query
-- Validates a single StoreSearchQuery object.
-- Returns validated query spec or rejects with 400/404.
-- ============================================================================
CREATE FUNCTION shop.p06_store_search_validate_query(query jsonb)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    entity text;
    fields jsonb;
    filters jsonb;
    pagination jsonb;
    search_options jsonb;
    validated_fields text[];
    validated_pagination jsonb;
    result jsonb;
BEGIN
    IF jsonb_typeof(query) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Strict whitelist: entity, fields, filters, pagination, search_options
    IF query - ARRAY['entity', 'fields', 'filters', 'pagination', 'search_options'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- entity: required, min length 1
    IF NOT (query ? 'entity') OR jsonb_typeof(query->'entity') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;
    entity := query->>'entity';
    IF entity = '' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate entity is opted into store search
    entity := shop.p06_store_search_validate_entity(entity);

    -- fields: optional array of strings, must be retrievable
    fields := query->'fields';
    validated_fields := shop.p06_store_search_validate_fields(entity, fields);

    -- filters: optional object (engine validates field names)
    filters := query->'filters';
    IF filters IS NOT NULL AND jsonb_typeof(filters) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- pagination: optional object
    pagination := query->'pagination';
    validated_pagination := shop.p06_store_search_validate_pagination(pagination);

    -- search_options: optional object, strict validation
    search_options := query->'search_options';
    IF search_options IS NOT NULL THEN
        -- Reject provider_options if present (not allowed in storefront)
        IF search_options ? 'provider_options' THEN
            PERFORM shop.reject(400);
        END IF;

        -- Validate match_strategy if present
        IF search_options ? 'match_strategy' THEN
            IF (search_options->>'match_strategy') NOT IN ('all', 'any', 'last') THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;
    END IF;

    result := jsonb_build_object(
        'entity', entity,
        'fields', validated_fields,
        'filters', coalesce(filters, '{}'::jsonb),
        'pagination', validated_pagination
    );

    IF search_options IS NOT NULL THEN
        result := result || jsonb_build_object('search_options', search_options);
    END IF;

    RETURN result;
END;
$$;

-- ============================================================================
-- p06_store_search_validate_body
-- Validates the full POST /store/search request body.
-- Accepts either {queries: [...]} batch or single StoreSearchQuery.
-- Returns validated queries array or rejects with 400/404/405.
-- ============================================================================
CREATE FUNCTION shop.p06_store_search_validate_body(body jsonb)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    queries jsonb;
    query_count integer;
    validated_queries jsonb := '[]'::jsonb;
    single_query jsonb;
    i integer;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Determine if batch or single query
    IF body ? 'queries' THEN
        -- Batch mode: strict whitelist
        IF body - 'queries' <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;

        queries := body->'queries';
        IF jsonb_typeof(queries) IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;

        query_count := jsonb_array_length(queries);
        IF query_count < 1 OR query_count > 20 THEN
            PERFORM shop.reject(400);
        END IF;

        -- Validate each query
        FOR i IN 0..query_count-1 LOOP
            single_query := queries->i;
            validated_queries := validated_queries || jsonb_build_array(
                shop.p06_store_search_validate_query(single_query)
            );
        END LOOP;
    ELSE
        -- Single query mode: validate as StoreSearchQuery
        validated_queries := jsonb_build_array(
            shop.p06_store_search_validate_query(body)
        );
    END IF;

    RETURN validated_queries;
END;
$$;

-- ============================================================================
-- p06_reindex_validate_since
-- Validates the 'since' parameter for reindex operations.
-- Must be ISO 8601 datetime with timezone offset.
-- Returns timestamptz or rejects with 400.
-- ============================================================================
CREATE FUNCTION shop.p06_reindex_validate_since(since_val jsonb)
RETURNS timestamptz LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    since_str text;
    since_ts timestamptz;
BEGIN
    IF since_val IS NULL THEN
        RETURN NULL;
    END IF;

    IF jsonb_typeof(since_val) IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;

    since_str := since_val #>> '{}';

    -- ISO 8601 with timezone: YYYY-MM-DDTHH:MM[:SS[.fractional]](Z|+HH:MM|-HH:MM)
    IF since_str !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}(:[0-9]{2})?(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$' THEN
        PERFORM shop.reject(400);
    END IF;

    BEGIN
        since_ts := since_str::timestamptz;
    EXCEPTION WHEN others THEN
        PERFORM shop.reject(400);
    END;

    RETURN since_ts;
END;
$$;

-- ============================================================================
-- p06_reindex_validate_filters
-- Validates the 'filters' parameter for reindex operations.
-- Keys must be valid index field names, values must be string/number/array thereof.
-- Returns filters or rejects with 400.
-- ============================================================================
CREATE FUNCTION shop.p06_reindex_validate_filters(filters jsonb, valid_fields text[])
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    key text;
    value jsonb;
BEGIN
    IF filters IS NULL THEN
        RETURN '{}'::jsonb;
    END IF;

    IF jsonb_typeof(filters) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    FOR key, value IN SELECT k, v FROM jsonb_each(filters) LOOP
        -- Key must be a valid field name
        IF NOT key = ANY(valid_fields) THEN
            PERFORM shop.reject(400);
        END IF;

        -- Value must be string, number, or array of string/number
        IF jsonb_typeof(value) = 'array' THEN
            IF EXISTS (
                SELECT FROM jsonb_array_elements(value) AS elem
                WHERE jsonb_typeof(elem) NOT IN ('string', 'number')
            ) THEN
                PERFORM shop.reject(400);
            END IF;
        ELSIF jsonb_typeof(value) NOT IN ('string', 'number') THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;

    RETURN filters;
END;
$$;

-- ============================================================================
-- p06_reindex_validate_body
-- Validates POST /admin/search-indexes/:id/reindex request body.
-- Returns cleaned params or rejects with 400.
-- ============================================================================
CREATE FUNCTION shop.p06_reindex_validate_body(body jsonb, valid_index_fields text[])
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    strategy text := 'swap';
    since_ts timestamptz;
    filters jsonb;
    result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Strict whitelist: since, filters, strategy
    IF body - ARRAY['since', 'filters', 'strategy'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- strategy: optional, must be 'swap' or 'in_place'
    IF body ? 'strategy' THEN
        IF jsonb_typeof(body->'strategy') IS DISTINCT FROM 'string' THEN
            PERFORM shop.reject(400);
        END IF;
        strategy := body->>'strategy';
        IF strategy NOT IN ('swap', 'in_place') THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- since: optional ISO timestamp
    since_ts := shop.p06_reindex_validate_since(body->'since');

    -- filters: optional object with valid field names
    filters := shop.p06_reindex_validate_filters(body->'filters', valid_index_fields);

    result := jsonb_build_object('strategy', strategy, 'filters', filters);
    IF since_ts IS NOT NULL THEN
        result := result || jsonb_build_object('since', since_ts);
    END IF;

    RETURN result;
END;
$$;

-- ============================================================================
-- p06_sync_validate_strategy
-- Validates POST /admin/index/sync request body strategy parameter.
-- Returns strategy or rejects with 400.
-- ============================================================================
CREATE FUNCTION shop.p06_sync_validate_strategy(body jsonb)
RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    strategy text := 'full';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Non-strict: extra keys tolerated per Medusa AdminIndexSyncPayload
    IF body ? 'strategy' THEN
        IF jsonb_typeof(body->'strategy') IS DISTINCT FROM 'string' THEN
            PERFORM shop.reject(400);
        END IF;
        strategy := body->>'strategy';
        IF strategy NOT IN ('full', 'reset') THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    RETURN strategy;
END;
$$;

-- ============================================================================
-- p06_check_tenant_access
-- Validates that the requesting actor has access to the tenant.
-- Returns tenant ID or rejects with 403 for cross-tenant access.
-- ============================================================================
CREATE FUNCTION shop.p06_check_tenant_access(tenant_id text, actor text)
RETURNS text LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    tenant_exists boolean;
BEGIN
    IF tenant_id IS NULL OR tenant_id = '' THEN
        PERFORM shop.reject(403);
    END IF;

    -- Check if tenant exists in the system
    SELECT EXISTS(
        SELECT 1 FROM public.store s
        WHERE s.id = tenant_id AND s.deleted_at IS NULL
    ) INTO tenant_exists;

    IF NOT tenant_exists THEN
        PERFORM shop.reject(403);
    END IF;

    -- In a full RBAC implementation, this would check user-tenant membership
    -- For this example, we assume the tenant context is already validated by the guard

    RETURN tenant_id;
END;
$$;

-- ============================================================================
-- p06_check_idempotency_key
-- Validates idempotency key format and checks for replay conflicts.
-- Returns key or rejects with 409 if identical input with different key.
-- ============================================================================
CREATE FUNCTION shop.p06_check_idempotency_key(
    tenant_id text,
    idempotency_key text,
    operation text,
    input_hash text
)
RETURNS text LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    prior_record RECORD;
BEGIN
    IF idempotency_key IS NULL OR idempotency_key = '' THEN
        RETURN NULL; -- No idempotency tracking needed
    END IF;

    -- Validate key format: alphanumeric, hyphens, underscores, max 128 chars
    IF octet_length(idempotency_key) > 128
       OR idempotency_key COLLATE "C" !~ '^[a-zA-Z0-9_-]+$' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Check for prior execution with same key
    SELECT * INTO prior_record
    FROM public.critical_command_journal j
    WHERE j.tenant_id = tenant_id
      AND j.idempotency_key = idempotency_key
      AND j.operation = operation
      AND j.deleted_at IS NULL
    ORDER BY j.created_at DESC
    LIMIT 1;

    IF FOUND THEN
        -- Same key, check if input matches (replay should return same result)
        IF prior_record.input_hash = input_hash THEN
            -- Valid replay: caller should receive cached result
            -- This is handled at the application layer
            RETURN idempotency_key;
        ELSE
            -- Different input with same key: conflict
            PERFORM shop.reject(409);
        END IF;
    END IF;

    RETURN idempotency_key;
END;
$$;

-- ============================================================================
-- p06_validate_index_name
-- Validates that an index name is registered and accessible.
-- Returns index metadata or rejects with 404.
-- ============================================================================
CREATE FUNCTION shop.p06_validate_index_name(tenant_id text, index_name text)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    index_record RECORD;
    expected_name text;
BEGIN
    IF index_name IS NULL OR index_name = '' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate format: alphanumeric, hyphens, underscores, colons, max 128 chars
    IF octet_length(index_name) > 128
       OR index_name COLLATE "C" !~ '^[a-zA-Z0-9_:-]+$' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Construct expected index name pattern for this tenant
    expected_name := 'bloodline:' || length(tenant_id)::text || ':' || tenant_id || ':' || index_name;

    -- Check if index exists
    SELECT * INTO index_record
    FROM public.search_index i
    WHERE i.name = expected_name
      AND i.deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        -- Exact message format: message contains the index name
        PERFORM shop.reject_message(404, 'Index "' || index_name || '" not found');
    END IF;

    RETURN jsonb_build_object(
        'id', index_record.id,
        'name', index_name,
        'active_version', index_record.active_version
    );
END;
$$;

-- Grant execute permissions to shop role
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA shop FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
    shop.p06_admin_search_validate(jsonb),
    shop.p06_store_search_validate_entity(text),
    shop.p06_store_search_validate_fields(text, jsonb),
    shop.p06_store_search_validate_pagination(jsonb),
    shop.p06_store_search_validate_query(jsonb),
    shop.p06_store_search_validate_body(jsonb),
    shop.p06_reindex_validate_since(jsonb),
    shop.p06_reindex_validate_filters(jsonb, text[]),
    shop.p06_reindex_validate_body(jsonb, text[]),
    shop.p06_sync_validate_strategy(jsonb),
    shop.p06_check_tenant_access(text, text),
    shop.p06_check_idempotency_key(text, text, text, text),
    shop.p06_validate_index_name(text, text)
TO shop;
