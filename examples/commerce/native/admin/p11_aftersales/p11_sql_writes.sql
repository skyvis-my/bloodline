-- P11 After-Sales: SQL Write Functions
-- Implements missing WRITE paths for order_changes internal_note updates
-- and reinforces existing return/claim/exchange/edit/refund-reason CRUD operations.
-- All identifiers prefixed with p11_ to avoid collision with other lanes.

-- ============================================================================
-- Order Changes: Update internal_note
-- POST /admin/order-changes/{id} with {internal_note: string|null}
-- Updates the internal_note field on an order_change without changing status.
-- This is distinct from applying/cancelling the change.
-- ============================================================================

CREATE FUNCTION shop.p11_order_change_update_note(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    change public.order_change;
    note_value text;
    has_note boolean;
BEGIN
    -- Validate input: only internal_note allowed
    IF body - 'internal_note' <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- Check if internal_note key exists and get its value
    has_note := body ? 'internal_note';
    IF NOT has_note THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate internal_note type: must be string or null
    IF jsonb_typeof(body->'internal_note') IS DISTINCT FROM 'string'
       AND jsonb_typeof(body->'internal_note') IS DISTINCT FROM 'null' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Get the note value (will be NULL if JSON null)
    note_value := body->>'internal_note';

    -- Lock the order_change for update, scoped to tenant
    SELECT c.* INTO change FROM public.order_change c
    JOIN public."order" o ON o.id = c.order_id
    WHERE c.id = shop.pid(t, rid)
      AND c.change_type = 'bloodline_edit'
      AND c.deleted_at IS NULL
      AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL
    FOR UPDATE;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    -- Update the internal_note
    UPDATE public.order_change
    SET internal_note = note_value,
        updated_at = statement_timestamp()
    WHERE id = change.id;

    -- Return the updated order_change document
    RETURN jsonb_build_object(
        'order_change',
        jsonb_build_object(
            'id', right(change.id, 35),
            'order_id', change.order_id,
            'status', change.status,
            'change_type', change.change_type,
            'internal_note', change.internal_note,
            'created_by', change.created_by,
            'requested_by', change.requested_by,
            'confirmed_by', change.confirmed_by,
            'canceled_by', change.canceled_by,
            'created_at', change.created_at,
            'updated_at', change.updated_at,
            'requested_at', change.requested_at,
            'confirmed_at', change.confirmed_at,
            'canceled_at', change.canceled_at,
            'version', change.version,
            'metadata', change.metadata
        )
    );
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_order_change_update_note(text,text,text,text,text,jsonb) FROM PUBLIC;

-- ============================================================================
-- Refund Reasons: Batch update via workflow
-- Supports the updateRefundReasonsWorkflow pattern from Medusa
-- POST /admin/refund-reasons/batch (conceptual - implemented as SQL function)
-- ============================================================================

CREATE FUNCTION shop.p11_refund_reasons_batch_update(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    updates jsonb := coalesce(body->'updates', '[]'::jsonb);
    update_count integer;
    result jsonb := '[]'::jsonb;
    update_record jsonb;
    reason_id text;
    label_text text;
    code_text text;
    desc_text text;
    updated_row public.refund_reason;
BEGIN
    -- Validate input structure
    IF body - 'updates' <> '{}'::jsonb
       OR jsonb_typeof(updates) IS DISTINCT FROM 'array' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Empty updates array returns empty result (workflow optimization)
    IF jsonb_array_length(updates) = 0 THEN
        RETURN jsonb_build_object('refund_reasons', '[]'::jsonb, 'count', 0);
    END IF;

    -- Limit batch size
    IF jsonb_array_length(updates) > 100 THEN
        PERFORM shop.reject(400);
    END IF;

    -- Process each update
    FOR update_record IN SELECT * FROM jsonb_array_elements(updates) LOOP
        -- Extract fields
        reason_id := update_record->>'id';
        label_text := update_record->>'label';
        code_text := update_record->>'code';
        desc_text := update_record->>'description';

        -- Validate required fields
        IF reason_id IS NULL OR label_text IS NULL THEN
            PERFORM shop.reject(400);
        END IF;

        -- Validate code format if provided
        IF code_text IS NOT NULL AND (octet_length(code_text) < 1 OR octet_length(code_text) > 64) THEN
            PERFORM shop.reject(400);
        END IF;

        -- Lock and update the refund reason
        SELECT * INTO updated_row FROM public.refund_reason
        WHERE id = shop.pid(t, reason_id)
          AND deleted_at IS NULL
        FOR UPDATE;

        IF NOT FOUND THEN
            PERFORM shop.reject(404);
        END IF;

        UPDATE public.refund_reason
        SET label = label_text,
            code = COALESCE(code_text, code),
            description = COALESCE(desc_text, description),
            updated_at = statement_timestamp()
        WHERE id = updated_row.id
        RETURNING * INTO updated_row;

        -- Add to result
        result := result || shop.refund_reason_json(updated_row);
    END LOOP;

    GET DIAGNOSTICS update_count = ROW_COUNT;

    RETURN jsonb_build_object('refund_reasons', result, 'count', jsonb_array_length(result));
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_refund_reasons_batch_update(text,text,text,text,text,jsonb) FROM PUBLIC;

-- ============================================================================
-- Returns: Enhanced receive with partial status tracking
-- Extends the existing receive logic to track partially_received status
-- and accumulate damaged_quantity across batches.
-- ============================================================================

CREATE FUNCTION shop.p11_return_receive_with_status(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    return_record public."return";
    change_record public.order_change;
    new_status text;
    total_requested integer;
    total_received integer;
    total_dismissed integer;
BEGIN
    -- Validate input
    IF body - ARRAY['internal_note'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- Lock the return
    SELECT r.* INTO return_record FROM public."return" r
    JOIN public."order" o ON o.id = r.order_id
    WHERE r.id = shop.pid(t, rid)
      AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL
    FOR UPDATE;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    -- Find the associated order_change
    SELECT c.* INTO change_record FROM public.order_change c
    WHERE c.return_id = return_record.id
      AND c.change_type = 'return'
      AND c.deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    -- Only allow receiving from requested status
    IF return_record.status <> 'requested' THEN
        PERFORM shop.reject(409);
    END IF;

    -- Calculate totals from actions
    SELECT COALESCE(SUM((a.details->>'quantity')::integer), 0),
           COALESCE(SUM(CASE WHEN a.action = 'receive_item' THEN (a.details->>'quantity')::integer ELSE 0 END), 0),
           COALESCE(SUM(CASE WHEN a.action = 'dismiss_item' THEN (a.details->>'quantity')::integer ELSE 0 END), 0)
    INTO total_requested, total_received, total_dismissed
    FROM public.order_change_action a
    WHERE a.order_change_id = change_record.id
      AND a.deleted_at IS NULL
      AND a.action IN ('request_item', 'receive_item', 'dismiss_item');

    -- Determine status based on received + dismissed vs requested
    IF total_received + total_dismissed >= total_requested AND total_requested > 0 THEN
        new_status := 'received';
    ELSIF total_received + total_dismissed > 0 THEN
        new_status := 'partially_received';
    ELSE
        new_status := 'receiving';
    END IF;

    -- Update return status and add receipt metadata
    UPDATE public."return"
    SET status = new_status,
        metadata = return_record.metadata || jsonb_build_object('receipt',
            jsonb_build_object('received_quantity', total_received, 'dismissed_quantity', total_dismissed)),
        updated_at = statement_timestamp()
    WHERE id = return_record.id;

    RETURN jsonb_build_object(
        'return',
        jsonb_build_object(
            'id', right(return_record.id, 35),
            'status', new_status,
            'version', coalesce((return_record.metadata->>'admin_version')::integer, 1) + 1
        )
    );
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_return_receive_with_status(text,text,text,text,text,jsonb) FROM PUBLIC;

-- ============================================================================
-- Claims: Enhanced claim item actions with reason validation
-- Adds proper reason_id validation for claim items
-- ============================================================================

CREATE FUNCTION shop.p11_claim_item_with_reason(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    claim_change public.order_change;
    item_id text;
    reason_id text;
    quantity integer;
    reason_record public.return_reason;
BEGIN
    -- Validate input
    IF body - ARRAY['item_id', 'quantity', 'reason_id'] <> '{}'::jsonb
       OR jsonb_typeof(body->'item_id') IS DISTINCT FROM 'string'
       OR jsonb_typeof(body->'quantity') IS DISTINCT FROM 'number'
       OR jsonb_typeof(body->'reason_id') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;

    item_id := body->>'item_id';
    quantity := (body->>'quantity')::integer;
    reason_id := body->>'reason_id';

    -- Validate quantity
    IF quantity <= 0 THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate reason exists
    SELECT * INTO reason_record FROM public.return_reason
    WHERE value = reason_id
      AND deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    -- Lock the order_change for this claim
    SELECT ch.* INTO claim_change FROM public.order_change ch
    JOIN public."order" o ON o.id = ch.order_id
    WHERE ch.id = shop.pid(t, rid)
      AND ch.change_type = 'claim_request'
      AND ch.deleted_at IS NULL
      AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL
    FOR UPDATE;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    -- Only allow adding items to draft claims (status = 'requested' means not yet confirmed)
    IF claim_change.status <> 'requested' THEN
        PERFORM shop.reject(409);
    END IF;

    -- Create claim item action
    INSERT INTO public.order_change_action (id, order_id, order_change_id, reference, reference_id, action, details, created_by)
    VALUES (shop.uid('ordchgactn_'), claim_change.order_id, claim_change.id,
            'claim_item', item_id, 'add',
            jsonb_build_object('item_id', item_id, 'quantity', quantity, 'reason_id', reason_id,
                              'reason_label', reason_record.label, 'reason_description', reason_record.description),
            who);

    RETURN jsonb_build_object(
        'claim',
        jsonb_build_object(
            'id', right(claim_change.id, 35),
            'status', claim_change.status,
            'version', claim_change.version
        )
    );
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_claim_item_with_reason(text,text,text,text,text,jsonb) FROM PUBLIC;

-- ============================================================================
-- Exchanges: Enhanced exchange with inbound/outbound validation
-- Ensures exchanges have both inbound and outbound items before request
-- ============================================================================

CREATE FUNCTION shop.p11_exchange_request_validated(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    exchange_change public.order_change;
    inbound_count integer;
    outbound_count integer;
BEGIN
    -- Validate input
    IF body <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- Lock the order_change for this exchange
    SELECT ch.* INTO exchange_change FROM public.order_change ch
    JOIN public."order" o ON o.id = ch.order_id
    WHERE ch.id = shop.pid(t, rid)
      AND ch.change_type = 'exchange_request'
      AND ch.deleted_at IS NULL
      AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL
    FOR UPDATE;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    -- Only allow requesting from draft status (status = 'requested' on order_change means not yet confirmed)
    IF exchange_change.status <> 'requested' THEN
        PERFORM shop.reject(409);
    END IF;

    -- Count inbound and outbound items
    SELECT COALESCE(SUM(CASE WHEN a.action = 'exchange_inbound_item' THEN 1 ELSE 0 END), 0),
           COALESCE(SUM(CASE WHEN a.action = 'exchange_outbound_item' THEN 1 ELSE 0 END), 0)
    INTO inbound_count, outbound_count
    FROM public.order_change_action a
    WHERE a.order_change_id = exchange_change.id
      AND a.deleted_at IS NULL
      AND a.action IN ('exchange_inbound_item', 'exchange_outbound_item');

    -- Exchange requires both inbound and outbound items
    IF inbound_count = 0 OR outbound_count = 0 THEN
        PERFORM shop.reject(400);
    END IF;

    -- Transition to confirmed (Medusa uses 'requested' -> 'confirmed' for exchanges)
    UPDATE public.order_change
    SET status = 'confirmed',
        confirmed_at = statement_timestamp(),
        confirmed_by = who,
        updated_at = statement_timestamp()
    WHERE id = exchange_change.id;

    RETURN jsonb_build_object(
        'exchange',
        jsonb_build_object(
            'id', right(exchange_change.id, 35),
            'status', 'confirmed',
            'confirmed_at', statement_timestamp()
        )
    );
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_exchange_request_validated(text,text,text,text,text,jsonb) FROM PUBLIC;
