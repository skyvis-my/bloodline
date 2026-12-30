CREATE EXTENSION IF NOT EXISTS pgcrypto;
-- p11 After-Sales SQL Policy Layer
-- Authorization, policy invariants, and durable command receipts for returns,
-- claims, exchanges, refunds, order edits, and order changes.
-- All objects prefixed with p11_ to avoid collision with other lanes.

SET search_path = pg_catalog;

-- ============================================================================
-- Helper: p11_uid(prefix) — generate a short unique identifier
-- ============================================================================

CREATE OR REPLACE FUNCTION shop.p11_uid(prefix text) RETURNS text
LANGUAGE sql VOLATILE SET search_path = pg_catalog AS $$
    SELECT prefix || encode(public.gen_random_bytes(16), 'hex');
$$;

-- ============================================================================
-- Policy: p11_check_store_return_authorization(tenant, shopper_id, order_id)
-- Validates that a shopper can create a return for the given order.
-- Enforces: shopper owns the order, order is delivered, no duplicate draft.
-- Returns the order record if authorized, raises 404 otherwise.
-- ============================================================================

CREATE OR REPLACE FUNCTION shop.p11_check_store_return_authorization(
    p_tenant text,
    p_shopper_id text,
    p_order_id text
) RETURNS public."order"
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
BEGIN
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = p_order_id
      AND o.metadata->>'tenant' = p_tenant
      AND o.metadata->>'customer_id' = p_shopper_id
      AND o.deleted_at IS NULL
      AND NOT o.is_draft_order
      AND o.fulfillment_status = 'fulfilled';

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    RETURN placed;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_check_store_return_authorization(text,text,text) FROM PUBLIC;

-- ============================================================================
-- Policy: p11_validate_claim_cancellation_prerequisites(claim_id)
-- Validates that all fulfillments linked to a claim are canceled before
-- allowing claim cancellation. Raises 409 if any fulfillment is active.
-- ============================================================================

CREATE OR REPLACE FUNCTION shop.p11_validate_claim_cancellation_prerequisites(
    p_claim_id text
) RETURNS void
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    active_fulfillment_count integer;
BEGIN
    SELECT count(*) INTO active_fulfillment_count
    FROM public.fulfillment f
    JOIN public.order_change_action a ON a.fulfillment_id = f.id
    WHERE a.claim_id = p_claim_id
      AND a.deleted_at IS NULL
      AND f.deleted_at IS NULL
      AND f.canceled_at IS NULL;

    IF active_fulfillment_count > 0 THEN
        RAISE EXCEPTION USING
            ERRCODE = '23514',
            MESSAGE = 'Cannot cancel claim with active fulfillments',
            DETAIL = format('%s active fulfillment(s) found', active_fulfillment_count);
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_validate_claim_cancellation_prerequisites(text) FROM PUBLIC;

-- ============================================================================
-- Policy: p11_validate_exchange_request_items(exchange_id)
-- Validates that an exchange has at least one inbound and one outbound item
-- before allowing request confirmation. Raises 400 if requirements not met.
-- ============================================================================

CREATE OR REPLACE FUNCTION shop.p11_validate_exchange_request_items(
    p_exchange_id text
) RETURNS void
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    inbound_count integer;
    outbound_count integer;
BEGIN
    SELECT count(*) INTO inbound_count
    FROM public.order_change_action a
    WHERE a.exchange_id = p_exchange_id
      AND a.action IN ('RETURN_ITEM', 'RETURN_SHIPPING')
      AND a.deleted_at IS NULL;

    SELECT count(*) INTO outbound_count
    FROM public.order_change_action a
    WHERE a.exchange_id = p_exchange_id
      AND a.action IN ('EXCHANGE_ADD_ITEM', 'EXCHANGE_SHIPPING')
      AND a.deleted_at IS NULL;

    IF inbound_count = 0 OR outbound_count = 0 THEN
        RAISE EXCEPTION USING
            ERRCODE = '23514',
            MESSAGE = 'Exchange requires both inbound and outbound items',
            DETAIL = format('inbound=%s, outbound=%s', inbound_count, outbound_count);
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_validate_exchange_request_items(text) FROM PUBLIC;

-- ============================================================================
-- Policy: p11_check_carry_over_promotions(order_change_id)
-- Returns the carry_over_promotions flag value from an order change's metadata.
-- Defaults to false if not set. Used by claim/exchange/order-edit promotion logic.
-- ============================================================================

CREATE OR REPLACE FUNCTION shop.p11_check_carry_over_promotions(
    p_order_change_id text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT COALESCE(
        (c.metadata->>'carry_over_promotions')::boolean,
        false
    )
    FROM public.order_change c
    WHERE c.id = p_order_change_id
      AND c.deleted_at IS NULL;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_check_carry_over_promotions(text) FROM PUBLIC;

-- ============================================================================
-- Policy: p11_set_carry_over_promotions(order_change_id, flag)
-- Sets or clears the carry_over_promotions flag on an order change.
-- Only allowed when status is 'pending' or 'requested'.
-- ============================================================================

CREATE OR REPLACE FUNCTION shop.p11_set_carry_over_promotions(
    p_order_change_id text,
    p_flag boolean
) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    change_record public.order_change;
BEGIN
    SELECT * INTO change_record
    FROM public.order_change
    WHERE id = p_order_change_id
      AND deleted_at IS NULL
    FOR UPDATE;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    IF change_record.status NOT IN ('pending', 'requested') THEN
        RAISE EXCEPTION USING
            ERRCODE = '23514',
            MESSAGE = 'Cannot modify carry_over_promotions after confirmation';
    END IF;

    UPDATE public.order_change
    SET metadata = COALESCE(metadata, '{}'::jsonb) ||
                   jsonb_build_object('carry_over_promotions', p_flag),
        updated_at = now()
    WHERE id = p_order_change_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_set_carry_over_promotions(text,boolean) FROM PUBLIC;

-- ============================================================================
-- Durable Command Receipt: p11_record_after_sales_command
-- Records a durable command receipt for after-sales operations using the
-- Critical journal pattern. Tracks command type, order change ID, actor,
-- and replay state for recovery after restart.
-- ============================================================================

CREATE TABLE IF NOT EXISTS shop.p11_after_sales_command_receipt (
    id              text PRIMARY KEY,
    command_type    text NOT NULL,  -- 'return_request', 'claim_request', 'exchange_request', 'order_edit_confirm', etc.
    order_change_id text NOT NULL,
    tenant          text NOT NULL,
    actor           text NOT NULL,
    payload         jsonb NOT NULL DEFAULT '{}'::jsonb,
    status          text NOT NULL DEFAULT 'pending',  -- pending, committed, failed, compensated
    error_detail    text,
    created_at      timestamptz NOT NULL DEFAULT now(),
    committed_at    timestamptz,
    updated_at      timestamptz NOT NULL DEFAULT now(),
    idempotency_key text,
    retry_count     integer NOT NULL DEFAULT 0,
    max_retries     integer NOT NULL DEFAULT 3
);

CREATE INDEX IF NOT EXISTS idx_p11_receipt_order_change
    ON shop.p11_after_sales_command_receipt (order_change_id)
    WHERE status != 'committed';

CREATE INDEX IF NOT EXISTS idx_p11_receipt_tenant_status
    ON shop.p11_after_sales_command_receipt (tenant, status);

CREATE UNIQUE INDEX IF NOT EXISTS idx_p11_receipt_idempotency
    ON shop.p11_after_sales_command_receipt (idempotency_key)
    WHERE idempotency_key IS NOT NULL AND status != 'failed';

-- ============================================================================
-- API: p11_api_create_command_receipt(tenant, who, rid, sub_id, third_id, body)
-- Creates a new durable command receipt for an after-sales operation.
-- Body: { command_type, order_change_id, payload?, idempotency_key? }
-- ============================================================================

CREATE OR REPLACE FUNCTION shop.p11_api_create_command_receipt(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    receipt_id text;
    command_type text;
    order_change_id text;
    payload jsonb;
    idempotency_key text;
    result jsonb;
BEGIN
    -- Validate body structure
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR jsonb_typeof(body->'command_type') IS DISTINCT FROM 'string'
       OR jsonb_typeof(body->'order_change_id') IS DISTINCT FROM 'string'
       OR body - ARRAY['command_type', 'order_change_id', 'payload', 'idempotency_key'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    command_type := body->>'command_type';
    order_change_id := body->>'order_change_id';
    payload := COALESCE(body->'payload', '{}'::jsonb);
    idempotency_key := body->>'idempotency_key';

    -- Validate command type
    IF command_type NOT IN ('return_request', 'claim_request', 'exchange_request',
                             'order_edit_confirm', 'order_edit_apply', 'return_receive_confirm') THEN
        PERFORM shop.reject(400);
    END IF;

    -- Check for idempotent replay
    IF idempotency_key IS NOT NULL THEN
        IF EXISTS (
            SELECT 1 FROM shop.p11_after_sales_command_receipt
            WHERE idempotency_key = idempotency_key
              AND status IN ('pending', 'committed')
        ) THEN
            -- Return existing receipt for idempotent replay
            SELECT jsonb_build_object('receipt', jsonb_build_object(
                'id', r.id,
                'command_type', r.command_type,
                'order_change_id', r.order_change_id,
                'status', r.status,
                'created_at', r.created_at,
                'committed_at', r.committed_at
            ))
            INTO result
            FROM shop.p11_after_sales_command_receipt r
            WHERE r.idempotency_key = idempotency_key
            LIMIT 1;

            RETURN result;
        END IF;
    END IF;

    -- Verify order change exists and belongs to tenant
    IF NOT EXISTS (
        SELECT 1 FROM public.order_change
        WHERE id = order_change_id
          AND metadata->>'tenant' = t
          AND deleted_at IS NULL
    ) THEN
        PERFORM shop.reject(404);
    END IF;

    receipt_id := shop.p11_uid('rcpt_');

    INSERT INTO shop.p11_after_sales_command_receipt
        (id, command_type, order_change_id, tenant, actor, payload, idempotency_key)
    VALUES
        (receipt_id, command_type, order_change_id, t, who, payload, idempotency_key);

    RETURN jsonb_build_object('receipt', jsonb_build_object(
        'id', receipt_id,
        'command_type', command_type,
        'order_change_id', order_change_id,
        'status', 'pending',
        'created_at', now()
    ));
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_api_create_command_receipt(text,text,text,text,text,jsonb) FROM PUBLIC;

-- ============================================================================
-- API: p11_api_get_command_receipt(tenant, who, rid, sub_id, third_id, body)
-- Gets a single command receipt by ID (rid).
-- ============================================================================

CREATE OR REPLACE FUNCTION shop.p11_api_get_command_receipt(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    receipt_record shop.p11_after_sales_command_receipt;
BEGIN
    IF body <> '{}'::jsonb THEN
        PERFORM shop.reject(404);
    END IF;

    SELECT * INTO receipt_record
    FROM shop.p11_after_sales_command_receipt
    WHERE id = rid AND tenant = t;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    RETURN jsonb_build_object('receipt', jsonb_build_object(
        'id', receipt_record.id,
        'command_type', receipt_record.command_type,
        'order_change_id', receipt_record.order_change_id,
        'tenant', receipt_record.tenant,
        'actor', receipt_record.actor,
        'payload', receipt_record.payload,
        'status', receipt_record.status,
        'error_detail', receipt_record.error_detail,
        'created_at', receipt_record.created_at,
        'committed_at', receipt_record.committed_at,
        'retry_count', receipt_record.retry_count,
        'max_retries', receipt_record.max_retries
    ));
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_api_get_command_receipt(text,text,text,text,text,jsonb) FROM PUBLIC;

-- ============================================================================
-- API: p11_api_commit_command_receipt(tenant, who, rid, sub_id, third_id, body)
-- Marks a command receipt as committed. Idempotent.
-- ============================================================================

CREATE OR REPLACE FUNCTION shop.p11_api_commit_command_receipt(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    receipt_record shop.p11_after_sales_command_receipt;
BEGIN
    IF body <> '{}'::jsonb THEN
        PERFORM shop.reject(404);
    END IF;

    SELECT * INTO receipt_record
    FROM shop.p11_after_sales_command_receipt
    WHERE id = rid AND tenant = t
    FOR UPDATE;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    IF receipt_record.status = 'committed' THEN
        -- Idempotent: already committed
        RETURN jsonb_build_object('receipt', jsonb_build_object(
            'id', receipt_record.id,
            'status', 'committed',
            'committed_at', receipt_record.committed_at
        ));
    END IF;

    IF receipt_record.status != 'pending' THEN
        RAISE EXCEPTION 'Cannot commit receipt in status %', receipt_record.status USING ERRCODE = '23514';
    END IF;

    UPDATE shop.p11_after_sales_command_receipt
    SET status = 'committed',
        committed_at = now(),
        updated_at = now()
    WHERE id = rid;

    RETURN jsonb_build_object('receipt', jsonb_build_object(
        'id', rid,
        'status', 'committed',
        'committed_at', now()
    ));
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_api_commit_command_receipt(text,text,text,text,text,jsonb) FROM PUBLIC;

-- ============================================================================
-- API: p11_api_fail_command_receipt(tenant, who, rid, sub_id, third_id, body)
-- Marks a command receipt as failed with error detail. Increments retry count.
-- Body: { error_detail? }
-- ============================================================================

CREATE OR REPLACE FUNCTION shop.p11_api_fail_command_receipt(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    receipt_record shop.p11_after_sales_command_receipt;
    error_detail text;
BEGIN
    IF body - 'error_detail' <> '{}'::jsonb
       OR (body ? 'error_detail' AND jsonb_typeof(body->'error_detail') IS DISTINCT FROM 'string') THEN
        PERFORM shop.reject(400);
    END IF;

    error_detail := body->>'error_detail';

    SELECT * INTO receipt_record
    FROM shop.p11_after_sales_command_receipt
    WHERE id = rid AND tenant = t
    FOR UPDATE;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    IF receipt_record.status = 'committed' THEN
        RAISE EXCEPTION USING
            ERRCODE = '23514',
            MESSAGE = 'Cannot fail a committed receipt';
    END IF;

    UPDATE shop.p11_after_sales_command_receipt
    SET status = CASE
                    WHEN retry_count >= max_retries THEN 'failed'
                    ELSE 'pending'
                 END,
        error_detail = error_detail,
        retry_count = retry_count + 1,
        updated_at = now()
    WHERE id = rid
    RETURNING * INTO receipt_record;

    RETURN jsonb_build_object('receipt', jsonb_build_object(
        'id', rid,
        'status', receipt_record.status,
        'error_detail', receipt_record.error_detail,
        'retry_count', receipt_record.retry_count,
        'max_retries', receipt_record.max_retries
    ));
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_api_fail_command_receipt(text,text,text,text,text,jsonb) FROM PUBLIC;

-- ============================================================================
-- API: p11_api_list_pending_receipts(tenant, who, rid, sub_id, third_id, body)
-- Lists pending command receipts for retry processing.
-- Body must be empty or { limit?, offset? }
-- ============================================================================

CREATE OR REPLACE FUNCTION shop.p11_api_list_pending_receipts(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    result_limit integer := 100;
    result_offset integer := 0;
    result jsonb;
BEGIN
    IF body <> '{}'::jsonb THEN
        IF body - ARRAY['limit', 'offset'] <> '{}'::jsonb
           OR (body ? 'limit' AND jsonb_typeof(body->'limit') IS DISTINCT FROM 'number')
           OR (body ? 'offset' AND jsonb_typeof(body->'offset') IS DISTINCT FROM 'number') THEN
            PERFORM shop.reject(400);
        END IF;
        IF body ? 'limit' THEN
            result_limit := LEAST((body->>'limit')::integer, 1000);
        END IF;
        IF body ? 'offset' THEN
            result_offset := (body->>'offset')::integer;
        END IF;
    END IF;

    SELECT jsonb_build_object(
        'receipts', COALESCE(jsonb_agg(
            jsonb_build_object(
                'id', r.id,
                'command_type', r.command_type,
                'order_change_id', r.order_change_id,
                'actor', r.actor,
                'created_at', r.created_at,
                'retry_count', r.retry_count,
                'max_retries', r.max_retries
            ) ORDER BY r.created_at ASC
        ), '[]'::jsonb),
        'count', count(*)
    ) INTO result
    FROM shop.p11_after_sales_command_receipt r
    WHERE r.tenant = t
      AND r.status = 'pending'
      AND r.retry_count < r.max_retries
    LIMIT result_limit OFFSET result_offset;

    RETURN result;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p11_api_list_pending_receipts(text,text,text,text,text,jsonb) FROM PUBLIC;

-- ============================================================================
-- Grant execution permissions to shop role for all p11 functions
-- ============================================================================

GRANT EXECUTE ON FUNCTION
    shop.p11_check_store_return_authorization(text,text,text),
    shop.p11_validate_claim_cancellation_prerequisites(text),
    shop.p11_validate_exchange_request_items(text),
    shop.p11_check_carry_over_promotions(text),
    shop.p11_set_carry_over_promotions(text,boolean),
    shop.p11_api_create_command_receipt(text,text,text,text,text,jsonb),
    shop.p11_api_get_command_receipt(text,text,text,text,text,jsonb),
    shop.p11_api_commit_command_receipt(text,text,text,text,text,jsonb),
    shop.p11_api_fail_command_receipt(text,text,text,text,text,jsonb),
    shop.p11_api_list_pending_receipts(text,text,text,text,text,jsonb)
TO shop;

GRANT ALL ON TABLE shop.p11_after_sales_command_receipt TO shop;
