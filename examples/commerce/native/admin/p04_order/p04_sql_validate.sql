-- P04 validation helpers: centralized request validation and error contracts
-- for admin order reads, cancellation, RMA flows, transfer and totals.
--
-- These functions extract and centralize validation patterns that were
-- previously inlined in handler functions, making error contracts explicit
-- and reusable across the order lifecycle.

-- Validate that a string matches the expected external ID format used by
-- Medusa-style resources (lowercase alphanumeric with hyphens/underscores).
CREATE FUNCTION shop.p04_validate_external_id(value text, field_name text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF value IS NULL OR octet_length(value) NOT BETWEEN 1 AND 64
       OR value IN ('-', '_')
       OR value COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'The ' || field_name || ' must be a valid identifier');
    END IF;
    RETURN value;
END;
$$;

-- Validate UUID format for transfer tokens and similar opaque identifiers.
CREATE FUNCTION shop.p04_validate_uuid(value text, field_name text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF value IS NULL
       OR value COLLATE "C" !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'The ' || field_name || ' must be a valid UUID');
    END IF;
    RETURN value;
END;
$$;

-- Validate email format consistent with Medusa's validator.
-- Returns the normalized email or raises 400 invalid_data.
CREATE FUNCTION shop.p04_validate_email(value text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF value IS NULL OR octet_length(value) > 254
       OR value !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'The email is not valid');
    END IF;
    RETURN value;
END;
$$;

-- Validate that a body JSON object contains only the allowed fields.
-- Raises 400 invalid_data if unknown fields are present.
CREATE FUNCTION shop.p04_validate_body_shape(body jsonb, allowed text[], context text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    extra text[];
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.api_error(400, 'invalid_data', context || ' must be a JSON object');
    END IF;
    SELECT array_agg(k) INTO extra
    FROM jsonb_object_keys(body) AS k
    WHERE NOT (k = ANY(allowed));
    IF extra IS NOT NULL AND cardinality(extra) > 0 THEN
        PERFORM shop.api_error(400, 'invalid_data',
            context || ' contains unknown fields: ' || array_to_string(extra, ', '));
    END IF;
END;
$$;

-- Validate that a required field is present and of the expected JSON type.
CREATE FUNCTION shop.p04_require_field(body jsonb, field_name text, expected_type text) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    value jsonb := body->field_name;
BEGIN
    IF value IS NULL OR jsonb_typeof(value) IS DISTINCT FROM expected_type THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'The ' || field_name || ' field is required and must be a ' || expected_type);
    END IF;
    RETURN value;
END;
$$;

-- Validate order status is one of the known enum values.
CREATE FUNCTION shop.p04_validate_order_status(status text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF status NOT IN ('pending', 'completed', 'draft', 'archived', 'canceled') THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid order status: ' || coalesce(status, 'null'));
    END IF;
    RETURN status;
END;
$$;

-- Validate fulfillment status is one of the known enum values.
CREATE FUNCTION shop.p04_validate_fulfillment_status(status text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF status NOT IN ('pending', 'partially_fulfilled', 'fulfilled', 'partially_shipped',
                       'shipped', 'partially_delivered', 'delivered', 'canceled') THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid fulfillment status: ' || coalesce(status, 'null'));
    END IF;
    RETURN status;
END;
$$;

-- Validate payment status is one of the known enum values.
CREATE FUNCTION shop.p04_validate_payment_status(status text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF status NOT IN ('not_paid', 'awaiting', 'authorized', 'partially_authorized',
                       'captured', 'partially_captured', 'canceled', 'requires_action') THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid payment status: ' || coalesce(status, 'null'));
    END IF;
    RETURN status;
END;
$$;

-- Validate order change type is one of the known enum values.
CREATE FUNCTION shop.p04_validate_change_type(change_type text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF change_type NOT IN ('edit', 'return', 'claim', 'exchange', 'transfer', 'update_order') THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid change type: ' || coalesce(change_type, 'null'));
    END IF;
    RETURN change_type;
END;
$$;

-- Validate order change status is one of the known enum values.
CREATE FUNCTION shop.p04_validate_change_status(status text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF status NOT IN ('pending', 'requested', 'confirmed', 'declined', 'canceled') THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid change status: ' || coalesce(status, 'null'));
    END IF;
    RETURN status;
END;
$$;

-- Validate that an order exists and belongs to the given tenant.
-- Returns the order row or raises 404.
CREATE FUNCTION shop.p04_validate_order_tenant(t text, rid text) RETURNS public."order"
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
BEGIN
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = rid AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL AND NOT o.is_draft_order;
    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN placed;
END;
$$;

-- Validate that an order exists, belongs to the tenant, and is locked for update.
-- Returns the order row or raises 404.
CREATE FUNCTION shop.p04_lock_order_tenant(t text, rid text) RETURNS public."order"
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
BEGIN
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = rid AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL AND NOT o.is_draft_order
    FOR UPDATE OF o;
    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN placed;
END;
$$;

-- Validate that an order is in a mutable state (not canceled, archived, or completed).
-- Raises 409 conflict if the order cannot be modified.
CREATE FUNCTION shop.p04_validate_order_mutable(placed public."order") RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF placed.status IN ('canceled', 'archived') OR placed.metadata ? 'completed_at' THEN
        PERFORM shop.reject(409);
    END IF;
END;
$$;

-- Validate that a numeric amount is within acceptable bounds.
-- Amount is in minor units (cents). Raises 400 if out of range.
CREATE FUNCTION shop.p04_validate_amount(body jsonb, field_name text, min_val bigint, max_val bigint) RETURNS bigint
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    value jsonb := body->field_name;
    amount bigint;
BEGIN
    IF value IS NULL OR jsonb_typeof(value) IS DISTINCT FROM 'number' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'The ' || field_name || ' field is required and must be a number');
    END IF;
    IF body->>field_name COLLATE "C" !~ '^-?[0-9]+$' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'The ' || field_name || ' must be an integer');
    END IF;
    amount := (body->>field_name)::bigint;
    IF amount < min_val OR amount > max_val THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'The ' || field_name || ' must be between ' || min_val || ' and ' || max_val);
    END IF;
    RETURN amount;
END;
$$;

-- Validate pagination parameters (limit and offset) with sensible defaults.
-- Returns a record with validated limit and offset values.
CREATE FUNCTION shop.p04_validate_pagination(body jsonb)
RETURNS TABLE(valid_limit integer, valid_offset integer)
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    raw_limit integer;
    raw_offset integer;
BEGIN
    raw_limit := coalesce((body->>'limit')::integer, 50);
    raw_offset := coalesce((body->>'offset')::integer, 0);

    IF raw_limit < 0 OR raw_limit > 100 THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'The limit must be between 0 and 100');
    END IF;
    IF raw_offset < 0 OR raw_offset > 1000000 THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'The offset must be between 0 and 1000000');
    END IF;

    valid_limit := raw_limit;
    valid_offset := raw_offset;
    RETURN NEXT;
END;
$$;

-- Validate that a locale code is well-formed and registered for the tenant's store.
-- Raises 400 if the locale is not available.
CREATE FUNCTION shop.p04_validate_locale(t text, locale_code text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF locale_code IS NULL OR octet_length(locale_code) > 12
       OR locale_code COLLATE "C" !~ '^[A-Za-z0-9]+(-[A-Za-z0-9]+)*$' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'The locale must be a valid BCP 47 language tag');
    END IF;
    IF NOT EXISTS (
        SELECT FROM public.store s
        JOIN public.store_locale link ON link.store_id = s.id AND link.deleted_at IS NULL
        JOIN public.locale l ON l.code = link.locale_code AND l.deleted_at IS NULL
        WHERE s.id = 'store_' || t AND s.deleted_at IS NULL
          AND (l.code = locale_code OR (l.code = 'en' AND locale_code = 'en-US'))
    ) THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'The locale ' || locale_code || ' is not available for this store');
    END IF;
    RETURN locale_code;
END;
$$;

-- Validate that a customer exists and belongs to the given tenant.
-- Returns the customer ID or raises 404.
CREATE FUNCTION shop.p04_validate_customer_tenant(t text, customer_id text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    internal_id text := shop.pid(t, customer_id);
BEGIN
    IF NOT EXISTS (
        SELECT FROM public.customer c
        WHERE c.id = internal_id AND c.deleted_at IS NULL
    ) THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN internal_id;
END;
$$;

-- Validate that a transfer token is present and well-formed for accept/decline operations.
-- Medusa expects a UUID token. Raises 400 not_allowed for invalid tokens.
CREATE FUNCTION shop.p04_validate_transfer_token(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    token text := body->>'token';
BEGIN
    IF token IS NULL OR octet_length(token) = 0 THEN
        PERFORM shop.api_error(400, 'not_allowed', 'Invalid token.');
    END IF;
    -- Accept both UUID format and opaque token strings
    IF octet_length(token) > 256 THEN
        PERFORM shop.api_error(400, 'not_allowed', 'Invalid token.');
    END IF;
    RETURN token;
END;
$$;

-- Validate that a fulfillment quantity does not exceed the available quantity.
-- Raises 400 if the quantity exceeds what is available for the item.
-- Note: This is a simplified check. The full validation in fulfilladmin_create
-- also handles inventory kits, shared items, and reservation tracking.
CREATE FUNCTION shop.p04_validate_fulfill_quantity(placed public."order", item_id text, requested_qty numeric)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    available_qty numeric;
    external_id text;
BEGIN
    -- Find the order item and check available quantity
    SELECT i.quantity - i.fulfilled_quantity, coalesce(p.metadata->>'external_id', l.id)
    INTO available_qty, external_id
    FROM public.order_item i
    JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
    LEFT JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = placed.metadata->>'tenant'
    WHERE i.order_id = placed.id AND i.version = placed.version AND i.deleted_at IS NULL
      AND ((l.id = item_id) OR p.metadata->>'external_id' = item_id)
    LIMIT 1;

    IF external_id IS NULL THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Item ' || item_id || ' not found in order');
    END IF;

    IF requested_qty > available_qty THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Quantity to fulfill exceeds the reserved quantity for the item: ' || external_id);
    END IF;
END;
$$;

-- Validate that a credit line amount does not exceed the order's pending difference.
-- Raises 409 if the amount would over-credit the order.
CREATE FUNCTION shop.p04_validate_credit_line_cap(placed public."order", line_amount numeric)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    credited numeric;
    order_total numeric;
BEGIN
    SELECT coalesce(sum(c.amount), 0) INTO credited
    FROM public.order_credit_line c
    WHERE c.order_id = placed.id AND c.deleted_at IS NULL;

    order_total := (placed.metadata#>>'{quote,total}')::numeric / 100;

    IF (credited + line_amount > order_total) IS NOT TRUE THEN
        -- Within bounds, no error
        RETURN;
    END IF;

    PERFORM shop.reject(409);
END;
$$;

-- Validate that no duplicate credit line exists with the same reference and reference_id.
-- Raises 409 if a duplicate is found.
CREATE FUNCTION shop.p04_validate_credit_line_unique(placed public."order", reference text, reference_id text)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF EXISTS (
        SELECT FROM public.order_credit_line c
        WHERE c.order_id = placed.id AND c.deleted_at IS NULL
          AND c.reference = reference AND c.reference_id = reference_id
    ) THEN
        PERFORM shop.reject(409);
    END IF;
END;
$$;

-- Validate that an order has no active (non-canceled) fulfillments before cancellation.
-- Raises 400 not_allowed if open fulfillments exist.
CREATE FUNCTION shop.p04_validate_no_open_fulfillments(placed public."order")
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF EXISTS (
        SELECT FROM public.order_fulfillment link
        JOIN public.fulfillment f ON f.id = link.fulfillment_id
        WHERE link.order_id = placed.id AND link.deleted_at IS NULL
          AND f.deleted_at IS NULL AND f.canceled_at IS NULL
    ) THEN
        PERFORM shop.api_error(400, 'not_allowed',
            'Cannot cancel order with active fulfillments. Cancel fulfillments first.');
    END IF;
END;
$$;

-- Validate that a completed order cannot be canceled.
-- Raises 400 not_allowed with a message directing to return/refund.
CREATE FUNCTION shop.p04_validate_cancel_not_completed(placed public."order")
RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF placed.metadata ? 'completed_at' THEN
        PERFORM shop.api_error(400, 'not_allowed',
            'A completed order cannot be canceled. Request a return or refund instead.');
    END IF;
END;
$$;

-- Validate country code immutability on address updates.
-- Raises 400 invalid_data if the country code is being changed.
CREATE FUNCTION shop.p04_validate_country_unchanged(prior_country text, new_country text)
RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF prior_country IS NOT NULL AND new_country IS NOT NULL
       AND lower(new_country COLLATE "C") <> lower(prior_country COLLATE "C") THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Country code cannot be changed');
    END IF;
END;
$$;

-- Validate that a transfer target customer is not a guest (has_account = true).
-- Used by AdminTransferOrder to reject transfers to guest accounts.
CREATE FUNCTION shop.p04_validate_transfer_target_not_guest(t text, customer_external_id text, order_id text)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    internal_id text := shop.pid(t, customer_external_id);
    has_account boolean;
    customer_email text;
BEGIN
    SELECT c.has_account, c.email INTO has_account, customer_email
    FROM public.customer c
    WHERE c.id = internal_id AND c.deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    IF NOT has_account THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Cannot transfer order: ' || order_id || ' to a guest customer account: ' || customer_email);
    END IF;
END;
$$;

-- Validate that a guest transfer target is actually a guest (has_account = false).
-- Used by AdminTransferOrderToGuest to reject transfers to registered customers.
CREATE FUNCTION shop.p04_validate_transfer_target_is_guest(t text, email text, order_id text)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    existing public.customer;
BEGIN
    SELECT c.* INTO existing
    FROM public.customer c
    WHERE c.email = email AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    LIMIT 1;

    IF FOUND AND existing.has_account THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Cannot transfer order: ' || order_id ||
            ' to registered customer account: ' || email || '. Only guest customers are allowed.');
    END IF;
END;
$$;

-- Validate that a guest transfer target is not the current order owner.
CREATE FUNCTION shop.p04_validate_transfer_not_same_customer(placed public."order", target_email text)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF placed.email = target_email THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Order: ' || placed.id || ' already belongs to customer: ' ||
            coalesce(placed.customer_id, 'unknown'));
    END IF;
END;
$$;

-- Validate that a store order transfer request comes from a customer who does not
-- already own the order (for orders owned by registered customers).
CREATE FUNCTION shop.p04_validate_store_transfer_requester(placed public."order", who text)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF placed.customer_id IS NOT NULL AND placed.metadata->>'subject' = who THEN
        PERFORM shop.api_error(400, 'not_allowed',
            'Order: ' || placed.id ||
            ' belongs to a registered customer and can''t be transferred by another customer');
    END IF;
END;
$$;

-- Validate that the order is not a draft order for storefront access.
-- Draft orders are invisible to the store API.
CREATE FUNCTION shop.p04_validate_not_draft(placed public."order")
RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF placed.is_draft_order THEN
        PERFORM shop.reject(404);
    END IF;
END;
$$;

-- Revoke execute from PUBLIC on all p04 validation functions to maintain
-- the security boundary. Only shop role can call these.
REVOKE EXECUTE ON FUNCTION
    shop.p04_validate_external_id(text, text),
    shop.p04_validate_uuid(text, text),
    shop.p04_validate_email(text),
    shop.p04_validate_body_shape(jsonb, text[], text),
    shop.p04_require_field(jsonb, text, text),
    shop.p04_validate_order_status(text),
    shop.p04_validate_fulfillment_status(text),
    shop.p04_validate_payment_status(text),
    shop.p04_validate_change_type(text),
    shop.p04_validate_change_status(text),
    shop.p04_validate_order_tenant(text, text),
    shop.p04_lock_order_tenant(text, text),
    shop.p04_validate_order_mutable(public."order"),
    shop.p04_validate_amount(jsonb, text, bigint, bigint),
    shop.p04_validate_pagination(jsonb),
    shop.p04_validate_locale(text, text),
    shop.p04_validate_customer_tenant(text, text),
    shop.p04_validate_transfer_token(jsonb),
    shop.p04_validate_fulfill_quantity(public."order", text, numeric),
    shop.p04_validate_credit_line_cap(public."order", numeric),
    shop.p04_validate_credit_line_unique(public."order", text, text),
    shop.p04_validate_no_open_fulfillments(public."order"),
    shop.p04_validate_cancel_not_completed(public."order"),
    shop.p04_validate_country_unchanged(text, text),
    shop.p04_validate_transfer_target_not_guest(text, text, text),
    shop.p04_validate_transfer_target_is_guest(text, text, text),
    shop.p04_validate_transfer_not_same_customer(public."order", text),
    shop.p04_validate_store_transfer_requester(public."order", text),
    shop.p04_validate_not_draft(public."order")
FROM PUBLIC;
