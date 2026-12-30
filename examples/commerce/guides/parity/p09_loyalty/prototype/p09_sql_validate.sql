-- p09 loyalty: Validation and error contract helpers for gift cards and store credit accounts.
-- These functions validate request bodies and enforce Medusa-shaped error responses.
-- All identifiers are prefixed p09_ to avoid collisions with other lanes.

-- Validate gift card creation body. Returns validated fields or raises 400.
-- Required: currency_code (string), value (integer, minor units).
-- Optional: code (string), line_item_id (string).
-- Auto-generates code if not provided: GIFT-XXXX-XXXX-XXXX-XXXX format.
CREATE FUNCTION shop.p09_gift_card_validate_body(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    currency_code text;
    value bigint;
    code text;
    line_item_id text;
BEGIN
    IF jsonb_typeof(body) <> 'object' THEN PERFORM shop.reject(400); END IF;

    -- currency_code is required
    IF NOT (body ? 'currency_code') OR jsonb_typeof(body->'currency_code') <> 'string' THEN
        RAISE EXCEPTION USING ERRCODE = 'BC400', MESSAGE = 'Commerce command refused';
    END IF;
    currency_code := body->>'currency_code';
    IF length(currency_code) < 1 OR length(currency_code) > 10 THEN PERFORM shop.reject(400); END IF;

    -- value is required, must be positive integer in minor units
    IF NOT (body ? 'value') OR jsonb_typeof(body->'value') IS DISTINCT FROM 'number' THEN
        RAISE EXCEPTION USING ERRCODE = 'BC400', MESSAGE = 'Commerce command refused';
    END IF;
    value := (body->>'value')::bigint;
    IF value <= 0 OR value > 1000000000 THEN PERFORM shop.reject(400); END IF;

    -- code is optional, but if provided must be non-empty string
    IF body ? 'code' THEN
        IF jsonb_typeof(body->'code') <> 'string' THEN PERFORM shop.reject(400); END IF;
        code := body->>'code';
        IF length(code) < 1 OR length(code) > 64 THEN PERFORM shop.reject(400); END IF;
    END IF;

    -- line_item_id is optional, but if provided must be string
    IF body ? 'line_item_id' THEN
        IF jsonb_typeof(body->'line_item_id') <> 'string' THEN PERFORM shop.reject(400); END IF;
        line_item_id := body->>'line_item_id';
    END IF;

    RETURN jsonb_build_object(
        'currency_code', upper(currency_code),
        'value', value,
        'code', code,
        'line_item_id', line_item_id
    );
END;
$$;

-- Generate an auto-generated gift card code in GIFT-XXXX-XXXX-XXXX-XXXX format.
-- Configurable prefix and section count via parameters.
CREATE FUNCTION shop.p09_gift_card_generate_code(prefix text, sections integer) RETURNS text
LANGUAGE plpgsql VOLATILE SET search_path = pg_catalog AS $$
DECLARE
    result text := prefix;
    i integer;
    section text;
BEGIN
    IF prefix IS NULL OR length(prefix) < 1 OR length(prefix) > 10 THEN PERFORM shop.reject(400); END IF;
    IF sections < 1 OR sections > 8 THEN PERFORM shop.reject(400); END IF;

    FOR i IN 1..sections LOOP
        section := upper(substring(replace(gen_random_uuid()::text, '-', '') from 1 for 4));
        result := result || '-' || section;
    END LOOP;

    RETURN result;
END;
$$;

-- Validate gift card update body. Only status and note are updatable.
CREATE FUNCTION shop.p09_gift_card_validate_update(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    status text;
    note text;
BEGIN
    IF jsonb_typeof(body) <> 'object' THEN PERFORM shop.reject(400); END IF;

    -- Only status and note are allowed
    IF body - ARRAY['status', 'note'] <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    -- status is optional, must be string if present
    IF body ? 'status' THEN
        IF jsonb_typeof(body->'status') <> 'string' THEN PERFORM shop.reject(400); END IF;
        status := body->>'status';
    END IF;

    -- note is optional, must be string if present
    IF body ? 'note' THEN
        IF jsonb_typeof(body->'note') <> 'string' THEN PERFORM shop.reject(400); END IF;
        note := body->>'note';
        IF length(note) > 500 THEN PERFORM shop.reject(400); END IF;
    END IF;

    RETURN jsonb_build_object('status', status, 'note', note);
END;
$$;

-- Validate store credit account creation body.
-- Required: currency_code (string).
-- Optional: customer_id (string, null for anonymous accounts), metadata (object).
CREATE FUNCTION shop.p09_sca_validate_create(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    currency_code text;
    customer_id text;
    metadata_val jsonb;
BEGIN
    IF jsonb_typeof(body) <> 'object' THEN PERFORM shop.reject(400); END IF;

    -- currency_code is required
    IF NOT (body ? 'currency_code') OR jsonb_typeof(body->'currency_code') <> 'string' THEN
        RAISE EXCEPTION USING ERRCODE = 'BC400', MESSAGE = 'Commerce command refused';
    END IF;
    currency_code := body->>'currency_code';
    IF length(currency_code) < 1 OR length(currency_code) > 10 THEN PERFORM shop.reject(400); END IF;

    -- customer_id is optional (null means anonymous account)
    IF body ? 'customer_id' THEN
        IF jsonb_typeof(body->'customer_id') IS DISTINCT FROM 'string' AND body->'customer_id' IS DISTINCT FROM 'null'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_typeof(body->'customer_id') = 'string' THEN
            customer_id := body->>'customer_id';
        END IF;
    END IF;

    -- metadata is optional, must be object if present
    IF body ? 'metadata' THEN
        IF jsonb_typeof(body->'metadata') <> 'object' THEN PERFORM shop.reject(400); END IF;
        metadata_val := body->'metadata';
    END IF;

    RETURN jsonb_build_object(
        'currency_code', lower(currency_code),
        'customer_id', customer_id,
        'metadata', metadata_val
    );
END;
$$;

-- Validate credit/debit amount. Must be positive integer.
CREATE FUNCTION shop.p09_validate_amount(amount_val jsonb, operation text) RETURNS bigint
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    amount bigint;
BEGIN
    IF jsonb_typeof(amount_val) IS DISTINCT FROM 'number' THEN
        RAISE EXCEPTION USING ERRCODE = 'BC400', MESSAGE = 'Commerce command refused';
    END IF;
    amount := (amount_val #>> '{}')::bigint;
    IF amount <= 0 OR amount > 1000000000 THEN
        RAISE EXCEPTION USING ERRCODE = 'BC400', MESSAGE = 'Commerce command refused';
    END IF;
    RETURN amount;
END;
$$;

-- Validate credit operation body. Requires amount (> 0), optional note.
CREATE FUNCTION shop.p09_credit_validate_body(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    amount bigint;
    note text;
BEGIN
    IF jsonb_typeof(body) <> 'object' THEN PERFORM shop.reject(400); END IF;

    -- Only amount and note are allowed
    IF body - ARRAY['amount', 'note'] <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    -- amount is required and must be positive
    IF NOT (body ? 'amount') THEN
        RAISE EXCEPTION USING ERRCODE = 'BC400', MESSAGE = 'Commerce command refused';
    END IF;
    amount := shop.p09_validate_amount(body->'amount', 'credit');

    -- note is optional, must be string if present
    IF body ? 'note' THEN
        IF jsonb_typeof(body->'note') <> 'string' THEN PERFORM shop.reject(400); END IF;
        note := body->>'note';
        IF length(note) > 500 THEN PERFORM shop.reject(400); END IF;
    END IF;

    RETURN jsonb_build_object('amount', amount, 'note', note);
END;
$$;

-- Validate debit operation body. Requires amount (> 0), optional note.
-- Same structure as credit but semantically different.
CREATE FUNCTION shop.p09_debit_validate_body(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    amount bigint;
    note text;
BEGIN
    IF jsonb_typeof(body) <> 'object' THEN PERFORM shop.reject(400); END IF;

    -- Only amount and note are allowed
    IF body - ARRAY['amount', 'note'] <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    -- amount is required and must be positive
    IF NOT (body ? 'amount') THEN
        RAISE EXCEPTION USING ERRCODE = 'BC400', MESSAGE = 'Commerce command refused';
    END IF;
    amount := shop.p09_validate_amount(body->'amount', 'debit');

    -- note is optional, must be string if present
    IF body ? 'note' THEN
        IF jsonb_typeof(body->'note') <> 'string' THEN PERFORM shop.reject(400); END IF;
        note := body->>'note';
        IF length(note) > 500 THEN PERFORM shop.reject(400); END IF;
    END IF;

    RETURN jsonb_build_object('amount', amount, 'note', note);
END;
$$;

-- Check insufficient balance for debit operation.
-- Raises 400 with "Insufficient balance" message if amount exceeds balance.
CREATE FUNCTION shop.p09_check_balance(balance bigint, amount bigint) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF amount > balance THEN
        RAISE EXCEPTION USING ERRCODE = 'BC400', MESSAGE = 'Commerce command refused';
    END IF;
END;
$$;

-- Validate query parameters for list operations.
-- Supports limit (0-1000), offset (0-1000000), and optional filters.
CREATE FUNCTION shop.p09_validate_list_params(body jsonb, allowed_filters text[]) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer;
    page_offset integer;
    filtered_body jsonb;
    filter_key text;
BEGIN
    IF jsonb_typeof(body) <> 'object' THEN PERFORM shop.reject(400); END IF;

    -- Build set of allowed keys: limit, offset, fields, plus any custom filters
    filtered_body := body - ARRAY['limit', 'offset', 'fields'];
    FOR filter_key IN SELECT unnest(allowed_filters) LOOP
        filtered_body := filtered_body - filter_key;
    END LOOP;

    -- Reject unknown keys
    IF filtered_body <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    -- Validate limit
    IF body ? 'limit' THEN
        IF (body->>'limit' ~ '^[0-9]{1,7}$') IS NOT TRUE THEN PERFORM shop.reject(400); END IF;
        page_limit := (body->>'limit')::integer;
        IF page_limit > 1000 THEN PERFORM shop.reject(400); END IF;
    ELSE
        page_limit := 50;
    END IF;

    -- Validate offset
    IF body ? 'offset' THEN
        IF (body->>'offset' ~ '^[0-9]{1,7}$') IS NOT TRUE THEN PERFORM shop.reject(400); END IF;
        page_offset := (body->>'offset')::integer;
        IF page_offset > 1000000 THEN PERFORM shop.reject(400); END IF;
    ELSE
        page_offset := 0;
    END IF;

    RETURN jsonb_build_object('limit', page_limit, 'offset', page_offset);
END;
$$;

-- Format a not-found error response for a given entity type and ID.
-- Returns JSONB with message and type fields matching Medusa shape.
CREATE FUNCTION shop.p09_not_found_response(entity_type text, entity_id text) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'message', entity_type || ' id not found: ' || entity_id,
        'type', 'not_found'
    );
$$;

-- Format an invalid_data error response with a custom message.
CREATE FUNCTION shop.p09_invalid_data_response(message_text text) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('message', message_text, 'type', 'invalid_data');
$$;

-- Validate store credit account claim body. Requires code (string).
CREATE FUNCTION shop.p09_claim_validate_body(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    code text;
BEGIN
    IF jsonb_typeof(body) <> 'object' THEN PERFORM shop.reject(400); END IF;

    -- Only code is allowed
    IF body - 'code' <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    -- code is required
    IF NOT (body ? 'code') OR jsonb_typeof(body->'code') <> 'string' THEN
        PERFORM shop.reject(400);
    END IF;
    code := body->>'code';
    IF length(code) < 1 OR length(code) > 64 THEN PERFORM shop.reject(400); END IF;

    RETURN jsonb_build_object('code', code);
END;
$$;

-- Validate cart gift card application body. Requires code (string).
CREATE FUNCTION shop.p09_cart_gift_card_validate(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    code text;
BEGIN
    IF jsonb_typeof(body) <> 'object' THEN PERFORM shop.reject(400); END IF;

    -- Only code is allowed
    IF body - 'code' <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    -- code is required
    IF NOT (body ? 'code') OR jsonb_typeof(body->'code') <> 'string' THEN
        PERFORM shop.reject(400);
    END IF;
    code := body->>'code';
    IF length(code) < 1 OR length(code) > 64 THEN PERFORM shop.reject(400); END IF;

    RETURN jsonb_build_object('code', code);
END;
$$;

-- Validate cart store credit application body. Requires amount (>= 0).
CREATE FUNCTION shop.p09_cart_store_credit_validate(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    amount bigint;
BEGIN
    IF jsonb_typeof(body) <> 'object' THEN PERFORM shop.reject(400); END IF;

    -- Only amount is allowed
    IF body - 'amount' <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    -- amount is required, can be 0 to clear credits
    IF NOT (body ? 'amount') OR jsonb_typeof(body->'amount') IS DISTINCT FROM 'number' THEN
        PERFORM shop.reject(400);
    END IF;
    amount := (body->>'amount')::bigint;
    IF amount < 0 OR amount > 1000000000 THEN PERFORM shop.reject(400); END IF;

    RETURN jsonb_build_object('amount', amount);
END;
$$;

REVOKE EXECUTE ON FUNCTION
    shop.p09_gift_card_validate_body(jsonb),
    shop.p09_gift_card_generate_code(text, integer),
    shop.p09_gift_card_validate_update(jsonb),
    shop.p09_sca_validate_create(jsonb),
    shop.p09_validate_amount(jsonb, text),
    shop.p09_credit_validate_body(jsonb),
    shop.p09_debit_validate_body(jsonb),
    shop.p09_check_balance(bigint, bigint),
    shop.p09_validate_list_params(jsonb, text[]),
    shop.p09_not_found_response(text, text),
    shop.p09_invalid_data_response(text),
    shop.p09_claim_validate_body(jsonb),
    shop.p09_cart_gift_card_validate(jsonb),
    shop.p09_cart_store_credit_validate(jsonb)
FROM PUBLIC;
