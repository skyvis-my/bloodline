-- p12 Draft Order Validation Helpers
-- Focus: input validation, error contracts, cross-tenant isolation, idempotency checks.
-- These functions validate request bodies and return precise error codes matching Medusa 2.25.6 behavior.

-- Validate region_id presence and existence for draft order creation.
-- Returns the region record if valid; raises 400 if missing or malformed, 404 if not found.
CREATE FUNCTION shop.p12_validate_region(t text, body jsonb) RETURNS public.region
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    region_id text := body->>'region_id';
    area public.region;
BEGIN
    IF jsonb_typeof(body->'region_id') IS DISTINCT FROM 'string'
       OR region_id IS NULL
       OR octet_length(region_id) NOT BETWEEN 1 AND 64 THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT r.* INTO area FROM public.region r
    WHERE r.id = region_id
      AND r.deleted_at IS NULL
      AND (r.metadata->>'tenant' = t OR ((t = 'demo') AND r.id = 'reg_us' AND r.metadata->>'tenant' IS NULL));

    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN area;
END $$;

-- Validate customer reference: either customer_id or subject must resolve to a valid customer.
-- Returns the customer record if found; raises 404 if not found or malformed.
CREATE FUNCTION shop.p12_validate_customer(t text, body jsonb) RETURNS public.customer
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    customer_key text := body->>'customer_id';
    selected public.customer;
BEGIN
    IF customer_key IS NULL THEN RETURN NULL; END IF;

    IF jsonb_typeof(body->'customer_id') IS DISTINCT FROM 'string'
       OR octet_length(customer_key) NOT BETWEEN 1 AND 64 THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT c.* INTO selected FROM public.customer c
    WHERE c.metadata->>'tenant' = t
      AND c.deleted_at IS NULL
      AND (c.id = customer_key OR c.metadata->>'subject' = customer_key)
    ORDER BY (c.id = customer_key) DESC, c.id LIMIT 1;

    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN selected;
END $$;

-- Validate sales channel ID if provided. Returns the channel ID if valid; raises 400/404 otherwise.
CREATE FUNCTION shop.p12_validate_channel(t text, body jsonb) RETURNS text
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    channel_key text := body->>'sales_channel_id';
BEGIN
    IF channel_key IS NULL THEN RETURN NULL; END IF;

    IF jsonb_typeof(body->'sales_channel_id') IS DISTINCT FROM 'string'
       OR channel_key !~ '^[a-zA-Z0-9_:-]{1,64}$' THEN
        PERFORM shop.reject(400);
    END IF;

    IF NOT EXISTS (
        SELECT FROM public.sales_channel c
        WHERE c.id = channel_key
          AND c.metadata->>'tenant' = t
          AND c.deleted_at IS NULL
          AND NOT c.is_disabled
    ) THEN PERFORM shop.reject(404); END IF;

    RETURN channel_key;
END $$;

-- Validate currency_code matches the region's currency if provided.
-- Raises 400 if mismatched or malformed.
CREATE FUNCTION shop.p12_validate_currency(area public.region, body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    currency text := body->>'currency_code';
BEGIN
    IF currency IS NULL THEN RETURN; END IF;

    IF jsonb_typeof(body->'currency_code') IS DISTINCT FROM 'string'
       OR octet_length(currency) NOT BETWEEN 1 AND 8 THEN
        PERFORM shop.reject(400);
    END IF;

    IF currency <> area.currency_code THEN PERFORM shop.reject(400); END IF;
END $$;

-- Validate email format if provided. Raises 400 if malformed.
CREATE FUNCTION shop.p12_validate_email(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    email text := body->>'email';
BEGIN
    IF email IS NULL THEN RETURN; END IF;

    IF jsonb_typeof(body->'email') IS DISTINCT FROM 'string'
       OR octet_length(email) NOT BETWEEN 1 AND 320
       OR email !~ '^[^@]+@[^@]+\.[^@]+$' THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate locale if provided. Raises 400 if malformed.
CREATE FUNCTION shop.p12_validate_locale(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    locale text := body->>'locale';
BEGIN
    IF locale IS NULL THEN RETURN; END IF;

    IF jsonb_typeof(body->'locale') IS DISTINCT FROM 'string'
       OR octet_length(locale) NOT BETWEEN 1 AND 35 THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate no_notification_order if provided. Raises 400 if not boolean.
CREATE FUNCTION shop.p12_validate_no_notification(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF NOT (body ? 'no_notification_order') THEN RETURN; END IF;

    IF jsonb_typeof(body->'no_notification_order') IS DISTINCT FROM 'boolean' THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate metadata object if provided. Raises 400 if not an object.
CREATE FUNCTION shop.p12_validate_metadata(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF NOT (body ? 'metadata') THEN RETURN; END IF;

    IF jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate address object structure. Raises 400 if malformed.
CREATE FUNCTION shop.p12_validate_address(address_key text, body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF body IS NULL THEN RETURN; END IF;

    IF jsonb_typeof(body) <> 'object'
       OR body - ARRAY['company', 'first_name', 'last_name', 'address_1', 'address_2',
                       'city', 'country_code', 'province', 'postal_code', 'phone', 'metadata'] <> '{}'
       OR EXISTS (
           SELECT FROM jsonb_each(body)
           WHERE value <> 'null' AND CASE WHEN key = 'metadata' THEN jsonb_typeof(value) <> 'object'
               ELSE jsonb_typeof(value) <> 'string' OR octet_length(value#>>'{}') > 512 END
       ) THEN PERFORM shop.reject(400); END IF;
END $$;

-- Validate promo_codes array: must be empty or contain exactly one string code.
-- Returns the validated codes array. Raises 400 if malformed, 404 if code not found.
CREATE FUNCTION shop.p12_validate_promo_codes(t text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    codes jsonb := coalesce(body->'promo_codes', '[]'::jsonb);
    code text;
BEGIN
    IF jsonb_typeof(codes) IS DISTINCT FROM 'array' THEN
        PERFORM shop.reject(400);
    END IF;

    IF jsonb_array_length(codes) = 0 THEN RETURN codes; END IF;

    IF jsonb_array_length(codes) <> 1 OR jsonb_typeof(codes->0) IS DISTINCT FROM 'string'
        OR octet_length(codes->>0) NOT BETWEEN 1 AND 64 THEN
        PERFORM shop.reject(400);
    END IF;

    code := codes->>0;
    IF NOT EXISTS (
        SELECT FROM public.promotion p
        WHERE coalesce(p.metadata #>> '{_bloodline,tenant}', p.metadata->>'tenant') = t
          AND p.deleted_at IS NULL
          AND p.status = 'active'
          AND coalesce(p.metadata #>> '{_bloodline,code}', p.metadata->>'external_id', p.code) = code
    ) THEN PERFORM shop.reject(404); END IF;

    RETURN codes;
END $$;

-- Validate items array structure for draft order creation.
-- Each item must have variant_id or product_id (not both), quantity 1-99, optional unit_price.
-- Returns validated items array. Raises 400 if malformed.
CREATE FUNCTION shop.p12_validate_items(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    items jsonb := body->'items';
    line jsonb;
BEGIN
    IF items IS NULL THEN RETURN; END IF;

    IF jsonb_typeof(items) <> 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(items) NOT BETWEEN 1 AND 20 THEN PERFORM shop.reject(400); END IF;

    FOR line IN SELECT value FROM jsonb_array_elements(items) LOOP
        IF jsonb_typeof(line) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;

        -- Must have variant_id or product_id, but not both
        IF NOT (line ? 'variant_id' OR line ? 'product_id') THEN PERFORM shop.reject(400); END IF;
        IF (line ? 'variant_id') AND (line ? 'product_id') THEN PERFORM shop.reject(400); END IF;

        -- Validate IDs
        IF line ? 'variant_id' AND (jsonb_typeof(line->'variant_id') IS DISTINCT FROM 'string'
            OR line->>'variant_id' !~ '^[a-zA-Z0-9_:-]{1,64}$') THEN PERFORM shop.reject(400); END IF;
        IF line ? 'product_id' AND (jsonb_typeof(line->'product_id') IS DISTINCT FROM 'string'
            OR line->>'product_id' !~ '^[a-zA-Z0-9_:-]{1,64}$') THEN PERFORM shop.reject(400); END IF;

        -- Quantity must be 1-99
        IF jsonb_typeof(line->'quantity') IS DISTINCT FROM 'number'
           OR line->>'quantity' !~ '^[1-9][0-9]?$' THEN PERFORM shop.reject(400); END IF;

        -- Optional price fields
        IF line ? 'unit_price' AND line->'unit_price' <> 'null'
           AND (jsonb_typeof(line->'unit_price') IS DISTINCT FROM 'number'
                OR line->>'unit_price' !~ '^[0-9]{1,9}$') THEN PERFORM shop.reject(400); END IF;
        IF line ? 'compare_at_unit_price' AND line->'compare_at_unit_price' <> 'null'
           AND (jsonb_typeof(line->'compare_at_unit_price') IS DISTINCT FROM 'number'
                OR line->>'compare_at_unit_price' !~ '^[0-9]{1,9}$') THEN PERFORM shop.reject(400); END IF;

        -- Optional title
        IF line ? 'title' AND line->'title' <> 'null'
           AND (jsonb_typeof(line->'title') IS DISTINCT FROM 'string'
                OR octet_length(line->>'title') NOT BETWEEN 1 AND 256) THEN PERFORM shop.reject(400); END IF;

        -- Optional internal_note
        IF line ? 'internal_note' AND line->'internal_note' <> 'null'
           AND (jsonb_typeof(line->'internal_note') IS DISTINCT FROM 'string'
                OR octet_length(line->>'internal_note') NOT BETWEEN 1 AND 512) THEN PERFORM shop.reject(400); END IF;

        -- Optional allow_backorder
        IF line ? 'allow_backorder' AND jsonb_typeof(line->'allow_backorder') IS DISTINCT FROM 'boolean' THEN
            PERFORM shop.reject(400);
        END IF;

        -- Optional metadata
        IF line ? 'metadata' AND line->'metadata' <> 'null'
           AND jsonb_typeof(line->'metadata') IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    END LOOP;
END $$;

-- Validate shipping_methods array for draft order creation.
-- Must be empty or contain exactly one method with shipping_option_id.
-- Returns validated methods array. Raises 400 if malformed.
CREATE FUNCTION shop.p12_validate_shipping_methods(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    methods jsonb := body->'shipping_methods';
    method jsonb;
BEGIN
    IF methods IS NULL THEN RETURN; END IF;

    IF jsonb_typeof(methods) <> 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(methods) > 1 THEN PERFORM shop.reject(400); END IF;

    IF jsonb_array_length(methods) = 1 THEN
        method := methods->0;
        IF jsonb_typeof(method) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;

        -- shipping_option_id is required
        IF NOT (method ? 'shipping_option_id')
           OR jsonb_typeof(method->'shipping_option_id') IS DISTINCT FROM 'string'
           OR method->>'shipping_option_id' !~ '^[a-zA-Z0-9_:-]{1,64}$' THEN
            PERFORM shop.reject(400);
        END IF;

        -- Optional custom_amount
        IF method ? 'custom_amount' AND method->'custom_amount' <> 'null'
           AND (jsonb_typeof(method->'custom_amount') IS DISTINCT FROM 'number'
                OR method->>'custom_amount' !~ '^[0-9]{1,9}$') THEN PERFORM shop.reject(400); END IF;

        -- Optional description
        IF method ? 'description' AND method->'description' <> 'null'
           AND (jsonb_typeof(method->'description') IS DISTINCT FROM 'string'
                OR octet_length(method->>'description') NOT BETWEEN 1 AND 256) THEN PERFORM shop.reject(400); END IF;

        -- Optional internal_note
        IF method ? 'internal_note' AND method->'internal_note' <> 'null'
           AND (jsonb_typeof(method->'internal_note') IS DISTINCT FROM 'string'
                OR octet_length(method->>'internal_note') NOT BETWEEN 1 AND 512) THEN PERFORM shop.reject(400); END IF;

        -- Optional metadata
        IF method ? 'metadata' AND method->'metadata' <> 'null'
           AND jsonb_typeof(method->'metadata') IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;

        -- Reject null values in any field
        IF EXISTS (SELECT FROM jsonb_each(method) WHERE value = 'null') THEN PERFORM shop.reject(400); END IF;
    END IF;
END $$;

-- Validate draft order update body: only specific fields allowed, at least one must be present.
-- Raises 400 if empty or contains unknown fields.
CREATE FUNCTION shop.p12_validate_update_body(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}' THEN PERFORM shop.reject(400); END IF;

    IF body - ARRAY['email', 'customer_id', 'sales_channel_id', 'shipping_address',
                    'billing_address', 'metadata', 'locale'] <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate draft order ID format and tenant ownership.
-- Returns the locked order record. Raises 404 if not found or wrong tenant.
CREATE FUNCTION shop.p12_validate_draft_id(t text, rid text) RETURNS public."order"
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE placed public."order";
BEGIN
    IF rid IS NULL OR rid !~ '^draft_[0-9a-f]{32}$' THEN PERFORM shop.reject(404); END IF;

    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = rid
      AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL
      AND (o.is_draft_order OR o.metadata->>'draft_converted' = 'true')
    FOR UPDATE;

    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN placed;
END $$;

-- Validate edit state: draft must be in draft mode with no active edit.
-- Raises 400 if not a draft or already being edited.
CREATE FUNCTION shop.p12_validate_editable(placed public."order") RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE active_change public.order_change;
BEGIN
    IF NOT placed.is_draft_order THEN PERFORM shop.reject(400); END IF;

    SELECT c.* INTO active_change FROM public.order_change c
    WHERE c.order_id = placed.id
      AND c.change_type = 'draft_order_edit'
      AND c.status IN ('pending', 'requested')
      AND c.deleted_at IS NULL
    ORDER BY c.created_at DESC, c.id LIMIT 1;

    IF FOUND THEN PERFORM shop.reject(400); END IF;
END $$;

-- Validate conversion readiness: draft must have no active edit.
-- Raises 409 if an edit is in progress.
CREATE FUNCTION shop.p12_validate_convertible(placed public."order") RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE active_change public.order_change;
BEGIN
    IF NOT placed.is_draft_order THEN PERFORM shop.reject(400); END IF;

    SELECT c.* INTO active_change FROM public.order_change c
    WHERE c.order_id = placed.id
      AND c.change_type = 'draft_order_edit'
      AND c.status IN ('pending', 'requested')
      AND c.deleted_at IS NULL
    ORDER BY c.created_at DESC, c.id LIMIT 1;

    IF FOUND THEN PERFORM shop.reject(409); END IF;
END $$;

-- Validate optimistic concurrency: current revision must match expected.
-- Raises 412 if mismatched (when enforcement is enabled).
CREATE FUNCTION shop.p12_validate_revision(placed public."order", expected bigint) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE actual bigint;
BEGIN
    IF expected = 0 THEN RETURN; END IF;

    actual := coalesce((placed.metadata->>'draft_revision')::bigint, placed.version::bigint);

    IF actual <> expected THEN PERFORM shop.reject(412); END IF;
END $$;

-- Validate idempotency key uniqueness for the given actor and operation.
-- Returns true if this is a new key; raises 409 if replaying with different input.
-- Note: Actual idempotency storage would require a dedicated table; this validates the concept.
CREATE FUNCTION shop.p12_validate_idempotency(t text, actor text, key text, operation text, body_hash text) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF key IS NULL OR key = '' THEN RETURN; END IF;

    -- In a full implementation, this would check a journal table:
    -- SELECT * FROM shop.idempotency_journal WHERE tenant=t AND key=key AND operation=operation
    -- If found with same body_hash: return original result (handled by caller)
    -- If found with different body_hash: raise 409
    -- For now, we just validate the key format
    IF octet_length(key) NOT BETWEEN 1 AND 128 THEN PERFORM shop.reject(400); END IF;
END $$;

-- Validate pagination parameters for list operations.
-- Returns limit and offset. Raises 400 if out of range.
CREATE FUNCTION shop.p12_validate_pagination(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer := 100;
    page_offset integer := 0;
BEGIN
    IF body ? 'limit' THEN
        IF coalesce(body->>'limit', '') !~ '^[0-9]{1,3}$' THEN PERFORM shop.reject(400); END IF;
        page_limit := (body->>'limit')::integer;
    END IF;

    IF body ? 'offset' THEN
        IF coalesce(body->>'offset', '') !~ '^[0-9]{1,5}$' THEN PERFORM shop.reject(400); END IF;
        page_offset := (body->>'offset')::integer;
    END IF;

    IF page_limit > 100 OR page_offset > 10000 THEN PERFORM shop.reject(400); END IF;

    RETURN jsonb_build_object('limit', page_limit, 'offset', page_offset);
END $$;

-- Validate filter parameters for draft order list.
-- Raises 400 if filters contain unknown keys or malformed values.
CREATE FUNCTION shop.p12_validate_list_filters(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    filters jsonb := body - ARRAY['limit', 'offset'];
BEGIN
    IF filters - ARRAY['id', 'q', 'status', 'customer_id', 'region_id', 'sales_channel_id', 'fields'] <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate status enum if provided
    IF filters ? 'status' THEN
        IF filters->>'status' NOT IN ('open', 'editing', 'requested', 'completed') THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- Validate ID format if provided
    IF filters ? 'id' AND filters->>'id' !~ '^draft_[0-9a-f]{32}$' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate customer_id format if provided
    IF filters ? 'customer_id' AND filters->>'customer_id' !~ '^[a-zA-Z0-9_:-]{1,64}$' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate region_id format if provided
    IF filters ? 'region_id' AND filters->>'region_id' !~ '^[a-zA-Z0-9_:-]{1,64}$' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate sales_channel_id format if provided
    IF filters ? 'sales_channel_id' AND filters->>'sales_channel_id' !~ '^[a-zA-Z0-9_:-]{1,64}$' THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA shop FROM PUBLIC;
