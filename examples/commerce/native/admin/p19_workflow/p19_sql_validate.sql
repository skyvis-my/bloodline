-- P19 request validation helpers for workflow engine, uploads, stores, regions.
-- These functions validate request inputs and produce error contracts matching
-- Medusa 2.25.6 upstream behavior. All identifiers prefixed with p19_ to avoid collisions.
-- Note: Workflow q/status filtering and cloud surface are implemented in p19_sql_reads.sql,
-- p19_sql_policy.sql, and p19_sql_writes.sql. This file focuses on parameter validation helpers.

-- ============================================================================
-- Workflow execution parameter validation
-- ============================================================================

-- Validate workflow execution list query parameters.
-- Matches AdminGetWorkflowExecutionsParams: q, transaction_id, workflow_id, state, status,
-- parent_run_id, created_at, limit (default 100), offset (default 0).
CREATE FUNCTION shop.p19_wf_list_params(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    q_val text := body->>'q';
    tx_val text := body->>'transaction_id';
    wf_val text := body->>'workflow_id';
    state_val text := body->>'state';
    status_val text := body->>'status';
    parent_val text := body->>'parent_run_id';
    created_val text := body->>'created_at';
    limit_val text := coalesce(body->>'limit', '100');
    offset_val text := coalesce(body->>'offset', '0');
BEGIN
    -- Only allowed keys
    IF body - ARRAY['q', 'transaction_id', 'workflow_id', 'state', 'status',
                     'parent_run_id', 'created_at', 'limit', 'offset'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- q must be string if present
    IF body ? 'q' AND jsonb_typeof(body->'q') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;

    -- transaction_id must be string if present
    IF body ? 'transaction_id' AND jsonb_typeof(body->'transaction_id') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;

    -- workflow_id must be string if present
    IF body ? 'workflow_id' AND jsonb_typeof(body->'workflow_id') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;

    -- state must be string if present
    IF body ? 'state' AND jsonb_typeof(body->'state') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;

    -- status must be valid enum value if present (delegates to p19_wf_valid_status in p19_sql_reads.sql)
    IF body ? 'status' THEN
        IF jsonb_typeof(body->'status') IS DISTINCT FROM 'string' THEN
            PERFORM shop.reject(400);
        END IF;
        IF NOT shop.p19_wf_valid_status(status_val) THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- parent_run_id must be string if present
    IF body ? 'parent_run_id' AND jsonb_typeof(body->'parent_run_id') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;

    -- created_at must be string if present
    IF body ? 'created_at' AND jsonb_typeof(body->'created_at') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;

    -- limit and offset validation
    IF limit_val COLLATE "C" !~ '^[0-9]{1,7}$' OR offset_val COLLATE "C" !~ '^[0-9]{1,7}$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF limit_val::int > 100 OR offset_val::int > 1000000 THEN
        PERFORM shop.reject(400);
    END IF;

    RETURN jsonb_build_object(
        'q', q_val,
        'transaction_id', tx_val,
        'workflow_id', wf_val,
        'state', state_val,
        'status', status_val,
        'parent_run_id', parent_val,
        'created_at', created_val,
        'limit', limit_val::int,
        'offset', offset_val::int
    );
END $$;

-- Validate AdminCreateWorkflowsRun input: { input?: any, transaction_id?: str }
CREATE FUNCTION shop.p19_wf_run_params(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    tx_val text := body->>'transaction_id';
BEGIN
    IF body - ARRAY['input', 'transaction_id'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    IF body ? 'transaction_id' THEN
        IF jsonb_typeof(body->'transaction_id') IS DISTINCT FROM 'string'
           OR tx_val !~ '^[A-Za-z0-9_-]{1,100}$' THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    RETURN jsonb_build_object('input', body->'input', 'transaction_id', tx_val);
END $$;

-- Validate AdminCreateWorkflowsAsyncResponse: { transaction_id: str, step_id: str, response?, compensate_input?, action? }
CREATE FUNCTION shop.p19_wf_step_action_params(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    tx_val text := body->>'transaction_id';
    step_val text := body->>'step_id';
    action_val text := body->>'action';
BEGIN
    IF body - ARRAY['transaction_id', 'step_id', 'response', 'compensate_input', 'action'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    IF jsonb_typeof(body->'transaction_id') IS DISTINCT FROM 'string'
       OR tx_val !~ '^[A-Za-z0-9_-]{1,100}$' THEN
        PERFORM shop.reject(400);
    END IF;

    IF jsonb_typeof(body->'step_id') IS DISTINCT FROM 'string'
       OR octet_length(step_val) > 256 THEN
        PERFORM shop.reject(400);
    END IF;

    IF body ? 'action' THEN
        IF jsonb_typeof(body->'action') IS DISTINCT FROM 'string'
           OR action_val NOT IN ('invoke', 'save', 'resume') THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'transaction_id', tx_val,
        'step_id', step_val,
        'response', body->'response',
        'compensate_input', body->'compensate_input',
        'action', action_val
    );
END $$;

-- Validate cancel/retry body: { transaction_id: str }
CREATE FUNCTION shop.p19_wf_cancel_retry_params(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    tx_val text := body->>'transaction_id';
BEGIN
    IF body - 'transaction_id' <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    IF jsonb_typeof(body->'transaction_id') IS DISTINCT FROM 'string'
       OR tx_val !~ '^[A-Za-z0-9_-]{1,100}$' THEN
        PERFORM shop.reject(400);
    END IF;

    RETURN tx_val;
END $$;

-- ============================================================================
-- Upload validation
-- ============================================================================

-- Validate presigned URL request body matching AdminUploadPreSignedUrl.
-- { originalname: str, mime_type: str, size: num, access?: "public"|"private" }
CREATE FUNCTION shop.p19_presigned_url_params(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    name_val text := body->>'originalname';
    mime_val text := body->>'mime_type';
    size_val text := body->>'size';
    access_val text := body->>'access';
BEGIN
    IF body - ARRAY['originalname', 'mime_type', 'size', 'access'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    IF jsonb_typeof(body->'originalname') IS DISTINCT FROM 'string'
       OR octet_length(name_val) > 256 OR btrim(name_val) = '' THEN
        PERFORM shop.reject(400);
    END IF;

    IF jsonb_typeof(body->'mime_type') IS DISTINCT FROM 'string'
       OR octet_length(mime_val) = 0 THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate MIME type format using existing upload validator
    IF NOT shop.upload_valid_media(mime_val) THEN
        PERFORM shop.reject(400);
    END IF;

    IF jsonb_typeof(body->'size') IS DISTINCT FROM 'number' THEN
        PERFORM shop.reject(400);
    END IF;

    IF size_val COLLATE "C" !~ '^[0-9]{1,10}$' THEN
        PERFORM shop.reject(400);
    END IF;

    IF body ? 'access' THEN
        IF jsonb_typeof(body->'access') IS DISTINCT FROM 'string'
           OR access_val NOT IN ('public', 'private') THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'originalname', name_val,
        'mime_type', mime_val,
        'size', size_val::bigint,
        'access', access_val
    );
END $$;

-- ============================================================================
-- Store settings validation
-- ============================================================================

-- Validate supported_currencies array for store update.
-- Each entry: { currency_code: str, is_default?: bool }
-- Must have exactly one default currency.
CREATE FUNCTION shop.p19_store_currencies_validate(currencies jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    count int;
    defaults int;
    code text;
    is_def bool;
    result jsonb := '[]'::jsonb;
BEGIN
    IF jsonb_typeof(currencies) IS DISTINCT FROM 'array' THEN
        PERFORM shop.reject(400);
    END IF;

    count := jsonb_array_length(currencies);
    IF count = 0 OR count > 100 THEN
        PERFORM shop.reject(400);
    END IF;

    defaults := 0;
    FOR i IN 0..count-1 LOOP
        code := currencies->i->>'currency_code';
        is_def := COALESCE((currencies->i->'is_default')::bool, false);

        IF jsonb_typeof(currencies->i->'currency_code') IS DISTINCT FROM 'string'
           OR octet_length(code) <> 3 OR code !~ '^[a-z]{3}$' THEN
            PERFORM shop.reject(400);
        END IF;

        IF is_def THEN
            defaults := defaults + 1;
        END IF;

        result := result || jsonb_build_object('currency_code', code, 'is_default', is_def);
    END LOOP;

    IF defaults <> 1 THEN
        PERFORM shop.reject(400);
    END IF;

    RETURN result;
END $$;

-- Validate supported_locales array for store update.
-- Each entry: { locale_code: str }
CREATE FUNCTION shop.p19_store_locales_validate(locales jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    count int;
    code text;
    result jsonb := '[]'::jsonb;
BEGIN
    IF jsonb_typeof(locales) IS DISTINCT FROM 'array' THEN
        PERFORM shop.reject(400);
    END IF;

    count := jsonb_array_length(locales);
    IF count > 100 THEN
        PERFORM shop.reject(400);
    END IF;

    FOR i IN 0..count-1 LOOP
        code := locales->i->>'locale_code';

        IF jsonb_typeof(locales->i->'locale_code') IS DISTINCT FROM 'string'
           OR octet_length(code) < 2 OR octet_length(code) > 10
           OR code !~ '^[a-z]{2}(-[A-Z]{2})?$' THEN
            PERFORM shop.reject(400);
        END IF;

        result := result || jsonb_build_object('locale_code', code);
    END LOOP;

    RETURN result;
END $$;

-- ============================================================================
-- Region validation
-- ============================================================================

-- Validate region creation/update body.
-- AdminCreateRegion/AdminUpdateRegion fields.
CREATE FUNCTION shop.p19_region_params(body jsonb, is_create boolean) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    name_val text := body->>'name';
    currency_val text := body->>'currency_code';
    countries jsonb := body->'countries';
    auto_taxes bool := COALESCE((body->'automatic_taxes')::bool, true);
    tax_inclusive bool := COALESCE((body->'is_tax_inclusive')::bool, false);
    providers jsonb := body->'payment_providers';
BEGIN
    IF is_create THEN
        -- Create requires name and currency_code
        IF body - ARRAY['name', 'currency_code', 'countries', 'automatic_taxes',
                         'is_tax_inclusive', 'payment_providers', 'metadata'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;

        IF jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
           OR octet_length(name_val) < 1 OR octet_length(name_val) > 256 THEN
            PERFORM shop.reject(400);
        END IF;

        IF jsonb_typeof(body->'currency_code') IS DISTINCT FROM 'string'
           OR octet_length(currency_val) <> 3 OR currency_val !~ '^[a-z]{3}$' THEN
            PERFORM shop.reject(400);
        END IF;
    ELSE
        -- Update allows partial fields
        IF body - ARRAY['name', 'currency_code', 'countries', 'automatic_taxes',
                         'is_tax_inclusive', 'payment_providers', 'metadata'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;

        IF body ? 'name' THEN
            IF jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
               OR octet_length(name_val) < 1 OR octet_length(name_val) > 256 THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;

        IF body ? 'currency_code' THEN
            IF jsonb_typeof(body->'currency_code') IS DISTINCT FROM 'string'
               OR octet_length(currency_val) <> 3 OR currency_val !~ '^[a-z]{3}$' THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;
    END IF;

    -- Validate countries array if present
    IF body ? 'countries' THEN
        IF jsonb_typeof(countries) IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_array_length(countries) > 250 THEN
            PERFORM shop.reject(400);
        END IF;
        -- Validate each country code
        FOR i IN 0..jsonb_array_length(countries)-1 LOOP
            IF jsonb_typeof(countries->i) IS DISTINCT FROM 'string'
               OR (countries->>i) !~ '^[a-z]{2}$' THEN
                PERFORM shop.reject(400);
            END IF;
        END LOOP;
    END IF;

    -- Validate payment_providers array if present
    IF body ? 'payment_providers' THEN
        IF jsonb_typeof(providers) IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_array_length(providers) > 3 THEN
            PERFORM shop.reject(400);
        END IF;
        FOR i IN 0..jsonb_array_length(providers)-1 LOOP
            IF jsonb_typeof(providers->i) IS DISTINCT FROM 'string'
               OR octet_length(providers->>i) > 256 THEN
                PERFORM shop.reject(400);
            END IF;
        END LOOP;
    END IF;

    RETURN jsonb_build_object(
        'name', name_val,
        'currency_code', currency_val,
        'countries', countries,
        'automatic_taxes', auto_taxes,
        'is_tax_inclusive', tax_inclusive,
        'payment_providers', providers
    );
END $$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA shop FROM PUBLIC;
