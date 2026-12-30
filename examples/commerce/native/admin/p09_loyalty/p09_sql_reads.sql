-- p09 loyalty: Medusa-shaped read projections for store credit accounts.
-- The native credit model stores account data in public.customer.metadata->'credit'.
-- These functions project that data into the Medusa store_credit_account shape
-- with proper tenant scoping, pagination, filtering and field selection.
-- All identifiers are prefixed p09_ to avoid collisions with other lanes.

-- Project a native credit JSON blob into the Medusa store_credit_account shape.
-- customer_id is the public.customer.id of the owning customer (or NULL for anonymous).
CREATE FUNCTION shop.p09_credit_document(credit jsonb, customer_id text) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', credit->>'id',
        'customer_id', customer_id,
        'currency_code', credit->>'currency',
        'balance', (credit->>'balance')::bigint,
        'credits', (credit->>'granted')::bigint,
        'debits', coalesce((credit->>'granted')::bigint, 0) - coalesce((credit->>'balance')::bigint, 0),
        'metadata', NULL,
        'code', NULL,
        'created_at', credit->>'created_at'
    );
$$;

-- Default fields for store credit account projections.
CREATE FUNCTION shop.p09_credit_fields() RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT ARRAY['id','customer_id','currency_code','balance','credits','debits',
                 'metadata','code','created_at'];
$$;

-- Admin: list all store credit accounts for the tenant.
-- Supports filters: customer_id, currency_code. Supports pagination: limit, offset.
-- Supports field selection via the fields query parameter.
CREATE FUNCTION shop.p09_credit_admin_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer;
    page_offset integer;
    fields text[];
    result jsonb;
BEGIN
    body := coalesce(body, '{}'::jsonb);
    IF jsonb_typeof(body) <> 'object'
       OR body - ARRAY['limit','offset','customer_id','currency_code','fields'] <> '{}'::jsonb
       OR (body ? 'limit' AND (body->>'limit' ~ '^[0-9]{1,7}$') IS NOT TRUE)
       OR (body ? 'offset' AND (body->>'offset' ~ '^[0-9]{1,7}$') IS NOT TRUE)
       OR (body ? 'customer_id' AND jsonb_typeof(body->'customer_id') <> 'string')
       OR (body ? 'currency_code' AND jsonb_typeof(body->'currency_code') <> 'string')
       OR (body ? 'fields' AND jsonb_typeof(body->'fields') <> 'string')
    THEN PERFORM shop.reject(400); END IF;

    page_limit := coalesce((body->>'limit')::integer, 50);
    page_offset := coalesce((body->>'offset')::integer, 0);
    IF page_limit > 1000 OR page_offset > 1000000 THEN PERFORM shop.reject(400); END IF;

    IF body ? 'fields' THEN
        fields := shop.customer_select_fields(body->>'fields', shop.p09_credit_fields(), shop.p09_credit_fields());
    END IF;

    WITH matches AS (
        SELECT c.id AS customer_key, c.metadata->'credit' AS credit
        FROM public.customer c
        WHERE c.metadata->>'tenant' = t
          AND c.has_account AND c.deleted_at IS NULL
          AND c.metadata ? 'credit'
          AND (NOT body ? 'customer_id' OR c.id = body->>'customer_id')
          AND (NOT body ? 'currency_code' OR lower(c.metadata->'credit'->>'currency') = lower(body->>'currency_code'))
    ), page AS (
        SELECT customer_key, credit,
            row_number() OVER (ORDER BY credit->>'created_at', customer_key) AS position
        FROM matches
        ORDER BY position LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object(
        'store_credit_accounts', coalesce(jsonb_agg(
            CASE WHEN fields IS NOT NULL
                THEN shop.customer_pick(shop.p09_credit_document(page.credit, page.customer_key), fields)
                ELSE shop.p09_credit_document(page.credit, page.customer_key)
            END ORDER BY page.position), '[]'::jsonb),
        'count', (SELECT count(*) FROM matches),
        'offset', page_offset,
        'limit', page_limit
    ) INTO result FROM page;
    RETURN result;
END;
$$;

-- Admin: get a single store credit account by its scacc_ id.
CREATE FUNCTION shop.p09_credit_admin_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    fields text[];
    result jsonb;
    credit jsonb;
    customer_key text;
BEGIN
    IF body - 'fields' <> '{}'::jsonb
       OR (body ? 'fields' AND jsonb_typeof(body->'fields') <> 'string')
    THEN PERFORM shop.reject(400); END IF;

    IF body ? 'fields' THEN
        fields := shop.customer_select_fields(body->>'fields', shop.p09_credit_fields(), shop.p09_credit_fields());
    END IF;

    SELECT c.id, c.metadata->'credit' INTO customer_key, credit
    FROM public.customer c
    WHERE c.metadata->>'tenant' = t
      AND c.has_account AND c.deleted_at IS NULL
      AND c.metadata->'credit'->>'id' = rid;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT CASE WHEN fields IS NOT NULL
        THEN shop.customer_pick(shop.p09_credit_document(credit, customer_key), fields)
        ELSE shop.p09_credit_document(credit, customer_key)
    END INTO result;
    RETURN jsonb_build_object('store_credit_account', result);
END;
$$;

-- Store: list store credit accounts for the authenticated customer.
-- Supports optional currency_code filter.
CREATE FUNCTION shop.p09_credit_store_list(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer;
    page_offset integer;
    fields text[];
    result jsonb;
BEGIN
    body := coalesce(body, '{}'::jsonb);
    IF jsonb_typeof(body) <> 'object'
       OR body - ARRAY['limit','offset','currency_code','fields'] <> '{}'::jsonb
       OR (body ? 'limit' AND (body->>'limit' ~ '^[0-9]{1,7}$') IS NOT TRUE)
       OR (body ? 'offset' AND (body->>'offset' ~ '^[0-9]{1,7}$') IS NOT TRUE)
       OR (body ? 'currency_code' AND jsonb_typeof(body->'currency_code') <> 'string')
       OR (body ? 'fields' AND jsonb_typeof(body->'fields') <> 'string')
    THEN PERFORM shop.reject(400); END IF;

    page_limit := coalesce((body->>'limit')::integer, 50);
    page_offset := coalesce((body->>'offset')::integer, 0);
    IF page_limit > 1000 OR page_offset > 1000000 THEN PERFORM shop.reject(400); END IF;

    IF body ? 'fields' THEN
        fields := shop.customer_select_fields(body->>'fields', shop.p09_credit_fields(), shop.p09_credit_fields());
    END IF;

    WITH matches AS (
        SELECT c.id AS customer_key, c.metadata->'credit' AS credit
        FROM public.customer c
        WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = who
          AND c.has_account AND c.deleted_at IS NULL
          AND c.metadata ? 'credit'
          AND (NOT body ? 'currency_code' OR lower(c.metadata->'credit'->>'currency') = lower(body->>'currency_code'))
    ), page AS (
        SELECT customer_key, credit,
            row_number() OVER (ORDER BY credit->>'created_at', customer_key) AS position
        FROM matches
        ORDER BY position LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object(
        'store_credit_accounts', coalesce(jsonb_agg(
            CASE WHEN fields IS NOT NULL
                THEN shop.customer_pick(shop.p09_credit_document(page.credit, page.customer_key), fields)
                ELSE shop.p09_credit_document(page.credit, page.customer_key)
            END ORDER BY page.position), '[]'::jsonb),
        'count', (SELECT count(*) FROM matches),
        'offset', page_offset,
        'limit', page_limit
    ) INTO result FROM page;
    RETURN result;
END;
$$;

-- Store: get a single store credit account by id, scoped to the authenticated customer.
CREATE FUNCTION shop.p09_credit_store_get(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    fields text[];
    result jsonb;
    credit jsonb;
    customer_key text;
BEGIN
    IF body - 'fields' <> '{}'::jsonb
       OR (body ? 'fields' AND jsonb_typeof(body->'fields') <> 'string')
    THEN PERFORM shop.reject(400); END IF;

    IF body ? 'fields' THEN
        fields := shop.customer_select_fields(body->>'fields', shop.p09_credit_fields(), shop.p09_credit_fields());
    END IF;

    SELECT c.id, c.metadata->'credit' INTO customer_key, credit
    FROM public.customer c
    WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = who
      AND c.has_account AND c.deleted_at IS NULL
      AND c.metadata->'credit'->>'id' = rid;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT CASE WHEN fields IS NOT NULL
        THEN shop.customer_pick(shop.p09_credit_document(credit, customer_key), fields)
        ELSE shop.p09_credit_document(credit, customer_key)
    END INTO result;
    RETURN jsonb_build_object('store_credit_account', result);
END;
$$;

REVOKE EXECUTE ON FUNCTION
    shop.p09_credit_admin_list(text,text,text,text,text,jsonb),
    shop.p09_credit_admin_get(text,text,text,text,text,jsonb),
    shop.p09_credit_store_list(text,text,text,jsonb),
    shop.p09_credit_store_get(text,text,text,jsonb)
FROM PUBLIC;
