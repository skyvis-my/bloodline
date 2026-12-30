-- p11 After-Sales Validation Helpers
-- Focus: input validation, error contracts, cross-tenant isolation for returns, claims,
-- exchanges, refund reasons, order edits and order changes.
-- These functions validate request bodies and return precise error codes matching Medusa 2.25.6 behavior.

-- Validate return creation body: requires order_id, optional location_id/description/internal_note/no_notification/metadata.
-- Raises 400 if malformed or contains unknown keys; raises 404 if order not found or wrong tenant.
CREATE FUNCTION shop.p11_validate_return_begin(t text, body jsonb) RETURNS public."order"
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    order_id text := body->>'order_id';
    placed public."order";
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['order_id','location_id','description','internal_note','no_notification','metadata'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'order_id') IS DISTINCT FROM 'string' OR order_id IS NULL OR octet_length(order_id) NOT BETWEEN 1 AND 64 THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'location_id' AND (jsonb_typeof(body->'location_id') IS DISTINCT FROM 'string'
        OR octet_length(body->>'location_id') NOT BETWEEN 1 AND 64) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'description' AND (jsonb_typeof(body->'description') IS DISTINCT FROM 'string'
        OR octet_length(body->>'description') > 1024) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'internal_note' AND (jsonb_typeof(body->'internal_note') IS DISTINCT FROM 'string'
        OR octet_length(body->>'internal_note') > 1024) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'no_notification' AND jsonb_typeof(body->'no_notification') IS DISTINCT FROM 'boolean' THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'metadata' AND body->'metadata' <> 'null' AND jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = order_id AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL AND NOT o.is_draft_order
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN placed;
END $$;

-- Validate claim creation body: requires order_id, kind (refund|fulfillment), amount, note.
-- Raises 400 if malformed, missing required fields, invalid kind enum, or amount <= 0 for refunds.
CREATE FUNCTION shop.p11_validate_claim_create(t text, body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    order_id text := body->>'order_id';
    kind text := body->>'kind';
    amount numeric;
    note text := body->>'note';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['order_id','kind','amount','note'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'order_id') IS DISTINCT FROM 'string' OR order_id IS NULL
        OR order_id !~ '^cart_[0-9a-f]{32}$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'kind') IS DISTINCT FROM 'string' OR kind NOT IN ('refund', 'fulfillment') THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'amount') IS DISTINCT FROM 'number' OR (body->>'amount') !~ '^[0-9]{1,19}$' THEN
        PERFORM shop.reject(400);
    END IF;
    amount := (body->>'amount')::numeric;
    IF amount > 9223372036854775807 OR (kind = 'refund' AND amount = 0) THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'note') IS DISTINCT FROM 'string' OR note !~ '[^[:space:]]'
        OR octet_length(note) > 1024 THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate exchange creation body: requires order_id, optional description/internal_note/metadata.
-- Raises 400 if malformed or contains unknown keys.
CREATE FUNCTION shop.p11_validate_exchange_create(t text, body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['order_id','description','internal_note','metadata'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'order_id') IS DISTINCT FROM 'string'
        OR coalesce(btrim(body->>'order_id'), '') = ''
        OR octet_length(body->>'order_id') > 64 THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'description' AND (jsonb_typeof(body->'description') IS DISTINCT FROM 'string'
        OR octet_length(body->>'description') > 1024) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'internal_note' AND (jsonb_typeof(body->'internal_note') IS DISTINCT FROM 'string'
        OR octet_length(body->>'internal_note') > 1024) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'metadata' AND body->'metadata' <> 'null' AND jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate exchange request readiness: must have at least 1 inbound and 1 outbound item.
-- Raises 400 if missing either side.
CREATE FUNCTION shop.p11_validate_exchange_requestable(change_id text) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    inbound_count integer;
    outbound_count integer;
BEGIN
    SELECT count(*) INTO inbound_count FROM public.order_change_action a
    WHERE a.order_change_id = change_id AND a.action IN ('return_items', 'exchange_inbound')
      AND a.deleted_at IS NULL;
    SELECT count(*) INTO outbound_count FROM public.order_change_action a
    WHERE a.order_change_id = change_id AND a.action IN ('exchange_outbound', 'item_add')
      AND a.deleted_at IS NULL;
    IF inbound_count = 0 OR outbound_count = 0 THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate return reason creation: requires value, label, description.
-- value must match ^[a-z0-9_][a-z0-9_-]{0,63}$. Label must be non-empty string <= 128 bytes.
-- Description must be string <= 1024 bytes. Raises 400 if malformed.
CREATE FUNCTION shop.p11_validate_return_reason_create(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['value','label','description'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'value') IS DISTINCT FROM 'string'
        OR body->>'value' !~ '^[a-z0-9_][a-z0-9_-]{0,63}$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'label') IS DISTINCT FROM 'string'
        OR (body->>'label') COLLATE "C" !~ '[^[:space:]]'
        OR octet_length(body->>'label') > 128 THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'description') IS DISTINCT FROM 'string'
        OR octet_length(body->>'description') > 1024 THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate refund reason creation: requires id (code), label, optional description.
-- id must match ^[a-z0-9_-]{1,64}$ and not be '-' or '_'. Label must be non-empty string <= 128 bytes.
-- Raises 400 if malformed.
CREATE FUNCTION shop.p11_validate_refund_reason_create(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    refund_code text := body->>'id';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['id','label','description'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
        OR refund_code !~ '^[a-z0-9_-]{1,64}$'
        OR refund_code IN ('-', '_') THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'label') IS DISTINCT FROM 'string'
        OR (body->>'label') COLLATE "C" !~ '[^[:space:]]'
        OR octet_length(body->>'label') > 128 THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'description' AND (jsonb_typeof(body->'description') IS DISTINCT FROM 'string'
        OR octet_length(body->>'description') > 1024) THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate refund reason update: allows label and/or description, rejects other keys.
-- Raises 400 if empty body or contains unknown keys.
CREATE FUNCTION shop.p11_validate_refund_reason_update(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['label','description'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF body = '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    IF body ? 'label' AND (jsonb_typeof(body->'label') IS DISTINCT FROM 'string'
        OR (body->>'label') COLLATE "C" !~ '[^[:space:]]'
        OR octet_length(body->>'label') > 128) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'description' AND (jsonb_typeof(body->'description') IS DISTINCT FROM 'string'
        OR octet_length(body->>'description') > 1024) THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate order edit creation: requires id, order_id, requested status, note.
-- id must match ^[a-z0-9][a-z0-9_-]{0,63}$. requested must be one of placed/shipped/delivered/cancelled.
-- note must be string <= 512 bytes. Raises 400 if malformed.
CREATE FUNCTION shop.p11_validate_order_edit_create(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    external_id text := body->>'id';
    order_id text := body->>'order_id';
    requested text := body->>'requested';
    note text := body->>'note';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['id','order_id','requested','note'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
        OR external_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'order_id') IS DISTINCT FROM 'string'
        OR order_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'requested') IS DISTINCT FROM 'string'
        OR requested NOT IN ('placed','shipped','delivered','cancelled') THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'note') IS DISTINCT FROM 'string'
        OR octet_length(note) > 512 THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate order change update: allows internal_note (string or null).
-- Raises 400 if body contains unknown keys or internal_note is neither string nor null.
CREATE FUNCTION shop.p11_validate_order_change_update(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['internal_note'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'internal_note' AND body->'internal_note' <> 'null'
        AND jsonb_typeof(body->'internal_note') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'internal_note' AND body->'internal_note' <> 'null'
        AND octet_length(body->>'internal_note') > 1024 THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate return request items body: requires items array with id and quantity per item.
-- Each item: id (string), quantity (positive number), optional reason_id/description/internal_note/metadata.
-- Raises 400 if malformed.
CREATE FUNCTION shop.p11_validate_return_request_items(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    items jsonb := body->'items';
    item jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['items'] <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    IF jsonb_typeof(items) IS DISTINCT FROM 'array' OR jsonb_array_length(items) = 0 THEN
        PERFORM shop.reject(400);
    END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(items) LOOP
        IF jsonb_typeof(item) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
        IF item - ARRAY['id','quantity','reason_id','description','internal_note','metadata'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_typeof(item->'id') IS DISTINCT FROM 'string' OR octet_length(item->>'id') NOT BETWEEN 1 AND 64 THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_typeof(item->'quantity') IS DISTINCT FROM 'number'
           OR item->>'quantity' !~ '^[1-9][0-9]*$' THEN
            PERFORM shop.reject(400);
        END IF;
        IF item ? 'reason_id' AND (jsonb_typeof(item->'reason_id') IS DISTINCT FROM 'string'
            OR octet_length(item->>'reason_id') NOT BETWEEN 1 AND 64) THEN
            PERFORM shop.reject(400);
        END IF;
        IF item ? 'description' AND (jsonb_typeof(item->'description') IS DISTINCT FROM 'string'
            OR octet_length(item->>'description') > 1024) THEN
            PERFORM shop.reject(400);
        END IF;
        IF item ? 'internal_note' AND (jsonb_typeof(item->'internal_note') IS DISTINCT FROM 'string'
            OR octet_length(item->>'internal_note') > 1024) THEN
            PERFORM shop.reject(400);
        END IF;
        IF item ? 'metadata' AND item->'metadata' <> 'null'
            AND jsonb_typeof(item->'metadata') IS DISTINCT FROM 'object' THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;
END $$;

-- Validate return receive items body: requires items array with id and quantity (>= 1).
-- Each item: id (string), quantity (positive number), optional description/internal_note.
-- Raises 400 if malformed or quantity is 0.
CREATE FUNCTION shop.p11_validate_return_receive_items(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    items jsonb := body->'items';
    item jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['items'] <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    IF jsonb_typeof(items) IS DISTINCT FROM 'array' OR jsonb_array_length(items) = 0 THEN
        PERFORM shop.reject(400);
    END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(items) LOOP
        IF jsonb_typeof(item) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
        IF item - ARRAY['id','quantity','description','internal_note'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_typeof(item->'id') IS DISTINCT FROM 'string' OR octet_length(item->>'id') NOT BETWEEN 1 AND 64 THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_typeof(item->'quantity') IS DISTINCT FROM 'number'
           OR item->>'quantity' !~ '^[1-9][0-9]*$' THEN
            PERFORM shop.reject(400);
        END IF;
        IF item ? 'description' AND (jsonb_typeof(item->'description') IS DISTINCT FROM 'string'
            OR octet_length(item->>'description') > 1024) THEN
            PERFORM shop.reject(400);
        END IF;
        IF item ? 'internal_note' AND (jsonb_typeof(item->'internal_note') IS DISTINCT FROM 'string'
            OR octet_length(item->>'internal_note') > 1024) THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;
END $$;

-- Validate return dismiss items body: requires items array with id and quantity (>= 1).
-- Each item: id (string), quantity (positive number), optional internal_note.
-- Raises 400 if malformed.
CREATE FUNCTION shop.p11_validate_return_dismiss_items(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    items jsonb := body->'items';
    item jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['items'] <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    IF jsonb_typeof(items) IS DISTINCT FROM 'array' OR jsonb_array_length(items) = 0 THEN
        PERFORM shop.reject(400);
    END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(items) LOOP
        IF jsonb_typeof(item) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
        IF item - ARRAY['id','quantity','internal_note'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_typeof(item->'id') IS DISTINCT FROM 'string' OR octet_length(item->>'id') NOT BETWEEN 1 AND 64 THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_typeof(item->'quantity') IS DISTINCT FROM 'number'
           OR item->>'quantity' !~ '^[1-9][0-9]*$' THEN
            PERFORM shop.reject(400);
        END IF;
        IF item ? 'internal_note' AND (jsonb_typeof(item->'internal_note') IS DISTINCT FROM 'string'
            OR octet_length(item->>'internal_note') > 1024) THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;
END $$;

-- Validate return shipping method body: requires shipping_option_id, optional custom_amount/description/internal_note/metadata.
-- custom_amount must be non-negative number. Raises 400 if malformed.
CREATE FUNCTION shop.p11_validate_return_shipping(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['shipping_option_id','custom_amount','description','internal_note','metadata'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'shipping_option_id') IS DISTINCT FROM 'string'
        OR octet_length(body->>'shipping_option_id') NOT BETWEEN 1 AND 64 THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'custom_amount' AND body->'custom_amount' <> 'null' THEN
        IF jsonb_typeof(body->'custom_amount') IS DISTINCT FROM 'number'
            OR body->>'custom_amount' !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    IF body ? 'description' AND (jsonb_typeof(body->'description') IS DISTINCT FROM 'string'
        OR octet_length(body->>'description') > 1024) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'internal_note' AND (jsonb_typeof(body->'internal_note') IS DISTINCT FROM 'string'
        OR octet_length(body->>'internal_note') > 1024) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'metadata' AND body->'metadata' <> 'null'
        AND jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate claim cancel body: optional no_notification boolean.
-- Raises 400 if no_notification is present but not boolean.
CREATE FUNCTION shop.p11_validate_claim_cancel(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['no_notification'] <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    IF body ? 'no_notification' AND jsonb_typeof(body->'no_notification') IS DISTINCT FROM 'boolean' THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate return confirm request body: optional no_notification boolean.
-- Raises 400 if no_notification is present but not boolean.
CREATE FUNCTION shop.p11_validate_return_confirm(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['no_notification'] <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    IF body ? 'no_notification' AND jsonb_typeof(body->'no_notification') IS DISTINCT FROM 'boolean' THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate pagination parameters for list operations.
-- Returns limit and offset. Raises 400 if out of range.
CREATE FUNCTION shop.p11_validate_pagination(body jsonb) RETURNS jsonb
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
    IF page_limit > 100 OR page_offset > 1000000 THEN PERFORM shop.reject(400); END IF;
    RETURN jsonb_build_object('limit', page_limit, 'offset', page_offset);
END $$;

-- Validate idempotency key format if provided.
-- Key must be non-empty string <= 128 bytes. Raises 400 if malformed.
CREATE FUNCTION shop.p11_validate_idempotency_key(key text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF key IS NULL OR key = '' THEN RETURN; END IF;
    IF octet_length(key) NOT BETWEEN 1 AND 128 THEN PERFORM shop.reject(400); END IF;
END $$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA shop FROM PUBLIC;
