-- P08 Payment SQL Writes: idempotency keys, credit lines, epsilon tolerance, partial capture
-- All identifiers prefixed with p08_ to avoid collision with other lanes.

-- ============================================================================
-- 1. Idempotency key support for refunds
-- ============================================================================

-- Extend refund table usage: add idempotency_key column if not present
-- Note: This assumes the public.refund table can accept an idempotency_key column.
-- If the column does not exist in the Medusa schema, this requires a migration.

CREATE FUNCTION shop.p08_refund_idempotency_check(order_id text, idempotency_key text, expected_amount numeric)
RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.refund r
        JOIN public.payment p ON p.id = r.payment_id AND p.deleted_at IS NULL
        JOIN public.payment_session s ON s.id = p.payment_session_id AND s.deleted_at IS NULL
        JOIN public.order_payment_collection link ON link.payment_collection_id = p.payment_collection_id
            AND link.order_id = order_id AND link.deleted_at IS NULL
        WHERE r.idempotency_key = idempotency_key
          AND r.deleted_at IS NULL
          AND r.status IN ('pending', 'succeeded')
          AND r.amount = expected_amount
    )
$$;

-- Check if a refund with the same idempotency key but different amount exists
CREATE FUNCTION shop.p08_refund_idempotency_conflict(order_id text, idempotency_key text, offered_amount numeric)
RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.refund r
        JOIN public.payment p ON p.id = r.payment_id AND p.deleted_at IS NULL
        JOIN public.order_payment_collection link ON link.payment_collection_id = p.payment_collection_id
            AND link.order_id = order_id AND link.deleted_at IS NULL
        WHERE r.idempotency_key = idempotency_key
          AND r.deleted_at IS NULL
          AND r.status IN ('pending', 'succeeded')
          AND r.amount <> offered_amount
    )
$$;

-- ============================================================================
-- 2. Credit line creation on refund
-- ============================================================================

-- Create a credit line for an order when a refund is issued
-- Medusa creates credit_lines to track refund amounts against the order balance
CREATE FUNCTION shop.p08_create_credit_line(order_id text, who text, refund_id text, amount numeric, reference text)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
BEGIN
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = order_id AND o.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    INSERT INTO public.credit_line (id, order_id, amount, raw_amount, reference, reference_id, created_by)
    VALUES (shop.uid('cl_'), order_id, amount, shop.raw(amount), reference, refund_id, who);

    -- Update order summary to reflect the new credit line
    UPDATE public."order"
    SET updated_at = now()
    WHERE id = order_id;
END;
$$;

-- Check if an order has an active order change (order-edit) that blocks refunds
CREATE FUNCTION shop.p08_order_has_active_change(order_id text)
RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.order_change oc
        WHERE oc.order_id = order_id
          AND oc.deleted_at IS NULL
          AND oc.status = 'confirmed'
    )
$$;

-- ============================================================================
-- 3. Currency epsilon tolerance for refunds
-- ============================================================================

-- Get the currency epsilon (smallest unit precision) for a given currency code
-- For USD, EUR: epsilon = 0.01 (1 cent)
-- For JPY: epsilon = 1 (no sub-unit)
CREATE FUNCTION shop.p08_currency_epsilon(currency_code text)
RETURNS numeric
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT CASE
        WHEN currency_code COLLATE "C" ~ '^(USD|EUR|GBP|AUD|CAD|CHF|CNY|SEK|NOK|DKK|NZD|SGD|HKD)$' THEN 0.01
        WHEN currency_code COLLATE "C" ~ '^(JPY|KRW)$' THEN 1
        ELSE 0.01
    END
$$;

-- Check if a refund amount is within epsilon tolerance of the captured amount
CREATE FUNCTION shop.p08_within_epsilon(offered numeric, available numeric, currency_code text)
RETURNS boolean
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT offered <= available + shop.p08_currency_epsilon(currency_code)
$$;

-- ============================================================================
-- 4. Partial capture support
-- ============================================================================

-- Capture a specific amount (less than or equal to authorized amount)
CREATE FUNCTION shop.p08_partial_capture(t text, who text, rid text, body jsonb, OUT document jsonb, OUT pending boolean)
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed record;
    collected public.payment_collection;
    opened public.payment_session;
    recorded_payment_id text := 'pay_' || rid;
    capture_amount numeric;
    capture_id text;
    already_captured numeric;
BEGIN
    IF rid IS NULL OR rid !~ '^paysess_[0-9a-f]{32}$' THEN
        PERFORM shop.reject(404);
    END IF;

    -- Parse optional amount from body (major units like 75.00, not minor units)
    IF body ? 'amount' THEN
        IF jsonb_typeof(body->'amount') IS DISTINCT FROM 'number'
            OR body->>'amount' !~ '^[0-9]+(\.[0-9]{1,2})?$' THEN
            PERFORM shop.reject(400);
        END IF;
        capture_amount := (body->>'amount')::numeric;
        IF capture_amount <= 0 THEN PERFORM shop.reject(400); END IF;
    END IF;

    -- Settlement commands lock the order before the collection.
    SELECT o.id, o.status, o.metadata, o.currency_code, pc.id AS collection_id
    INTO placed
    FROM public.payment_session s
    JOIN public.payment_collection pc ON pc.id = s.payment_collection_id AND pc.deleted_at IS NULL
    JOIN public.order_payment_collection link ON link.payment_collection_id = pc.id AND link.deleted_at IS NULL
    JOIN public."order" o ON o.id = link.order_id AND o.deleted_at IS NULL AND NOT o.is_draft_order
    WHERE s.id = rid AND s.deleted_at IS NULL
      AND pc.metadata->>'cart_id' = o.id AND pc.metadata->>'tenant' = t
      AND o.metadata->>'tenant' = t AND pc.metadata->>'subject' = coalesce(o.metadata->>'payment_subject', o.metadata->>'subject')
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT pc.* INTO collected FROM public.payment_collection pc
    WHERE pc.id = placed.collection_id AND pc.deleted_at IS NULL
      AND pc.metadata->>'tenant' = t AND pc.metadata->>'cart_id' = placed.id
      AND pc.metadata->>'subject' = coalesce(placed.metadata->>'payment_subject', placed.metadata->>'subject')
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT s.* INTO opened FROM public.payment_session s
    WHERE s.id = rid AND s.payment_collection_id = collected.id AND s.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF opened.provider_id NOT IN ('pp_system_default', 'pp_external') THEN
        PERFORM shop.reject(409);
    END IF;
    IF opened.provider_id = 'pp_external' AND opened.status IN ('pending_authorization', 'error') THEN
        pending := opened.status = 'pending_authorization';
        document := shop.payment_get(t, who, rid, '{}'::jsonb);
        RETURN;
    END IF;
    IF opened.status NOT IN ('pending', 'authorized') THEN
        PERFORM shop.reject(409);
    END IF;

    -- Calculate already captured amount
    SELECT COALESCE(SUM(c.amount), 0) INTO already_captured
    FROM public.capture c
    JOIN public.payment p ON p.id = c.payment_id AND p.deleted_at IS NULL
    WHERE p.payment_session_id = rid AND p.payment_collection_id = collected.id
      AND c.deleted_at IS NULL;

    -- Determine capture amount: use provided amount or remaining authorized amount
    IF capture_amount IS NULL THEN
        capture_amount := collected.amount - already_captured;
    END IF;

    -- Check if already fully captured
    IF already_captured >= collected.amount AND capture_amount <= 0 THEN
        pending := false;
        document := shop.payment_get(t, who, rid, '{}'::jsonb);
        RETURN;
    END IF;

    -- Validate capture amount does not exceed remaining authorized amount
    IF capture_amount > (collected.amount - already_captured) THEN
        PERFORM shop.reject(400);
    END IF;

    IF collected.metadata->'version' IS DISTINCT FROM placed.metadata->'version' THEN
        PERFORM shop.reject(412);
    END IF;

    IF placed.status = 'canceled' OR coalesce(placed.metadata->>'status', '') NOT IN ('placed', 'shipped', 'delivered')
       OR collected.status NOT IN ('not_paid', 'awaiting', 'authorized')
       OR collected.currency_code <> placed.currency_code OR opened.currency_code <> collected.currency_code
       OR capture_amount <= 0
       OR (opened.provider_id = 'pp_system_default' AND shop.external_payment_session(placed.id, false))
       OR EXISTS (
           SELECT FROM public.order_payment_collection link
           JOIN public.payment p ON p.payment_collection_id = link.payment_collection_id
           WHERE link.order_id = placed.id AND link.deleted_at IS NULL
       ) THEN
        PERFORM shop.reject(409);
    END IF;

    capture_id := shop.uid('paycap_');

    -- Handle external provider capture
    IF opened.provider_id = 'pp_external' THEN
        PERFORM provider_payment.enqueue('capture', capture_id, t, who, placed.id, collected.id, rid, capture_amount);
        UPDATE public.payment_session SET status = 'pending_authorization', updated_at = now() WHERE id = rid;
    ELSE
        -- Record the payment and capture
        IF NOT EXISTS (SELECT FROM public.payment p WHERE p.id = recorded_payment_id AND p.deleted_at IS NULL) THEN
            INSERT INTO public.payment (id, amount, raw_amount, currency_code, provider_id, captured_at,
                payment_collection_id, payment_session_id)
            VALUES (recorded_payment_id, collected.amount, collected.raw_amount, collected.currency_code, opened.provider_id,
                now(), collected.id, opened.id);
        END IF;

        INSERT INTO public.capture (id, amount, raw_amount, payment_id, created_by)
        VALUES (capture_id, capture_amount, shop.raw(capture_amount), recorded_payment_id, who);

        -- Update session status
        UPDATE public.payment_session
        SET status = 'authorized', authorized_at = coalesce(opened.authorized_at, now()), updated_at = now()
        WHERE id = opened.id;

        -- Update collection captured amount
        UPDATE public.payment_collection
        SET captured_amount = coalesce(captured_amount, 0) + capture_amount,
            raw_captured_amount = shop.raw(coalesce(captured_amount, 0) + capture_amount),
            updated_at = now()
        WHERE id = collected.id;

        -- Mark as completed if fully captured
        IF (coalesce(collected.captured_amount, 0) + capture_amount) >= collected.amount THEN
            UPDATE public.payment_collection
            SET status = 'completed', completed_at = now()
            WHERE id = collected.id;
        END IF;

        PERFORM shop.settle(placed.id, 'capture', capture_id, capture_amount);
    END IF;

    pending := opened.provider_id = 'pp_external';
    document := shop.payment_get(t, who, rid, '{}'::jsonb);
    RETURN;
END;
$$;

-- ============================================================================
-- 5. Enhanced refund with idempotency, credit lines, and epsilon tolerance
-- ============================================================================

CREATE FUNCTION shop.p08_refund_enhanced(t text, who text, rid text, body jsonb, OUT document jsonb, OUT pending boolean)
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    ordered public."order";
    collected public.payment_collection;
    payment_id text;
    provider text;
    reason text := body->>'reason';
    refund_amount numeric;
    session_left numeric;
    order_left numeric;
    saved public.refund;
    idempotency_key text := body->>'idempotency_key';
    has_active_change boolean;
    epsilon numeric;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate body structure: allow amount, reason, idempotency_key
    IF body - ARRAY['amount', 'reason', 'idempotency_key'] <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate reason if provided
    IF body ? 'reason' THEN
        IF jsonb_typeof(body->'reason') IS DISTINCT FROM 'string'
            OR octet_length(reason) > 512 OR btrim(reason) = ''
            OR btrim(reason) COLLATE "C" ~ '[[:cntrl:]]' THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- Validate idempotency_key if provided
    IF body ? 'idempotency_key' THEN
        IF jsonb_typeof(body->'idempotency_key') IS DISTINCT FROM 'string'
            OR octet_length(idempotency_key) = 0
            OR octet_length(idempotency_key) > 128 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- Validate amount
    IF body ? 'amount' THEN
        IF jsonb_typeof(body->'amount') IS DISTINCT FROM 'number'
            OR body->>'amount' !~ '^[1-9][0-9]{0,18}(\.[0-9]{1,2})?$' THEN
            PERFORM shop.reject(400);
        END IF;
        refund_amount := (body->>'amount')::numeric;
        IF refund_amount <= 0 THEN PERFORM shop.reject(400); END IF;
    END IF;

    -- Lock the order first
    SELECT o.* INTO ordered
    FROM public.payment_session s
    JOIN public.payment_collection c ON c.id = s.payment_collection_id
        AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
    JOIN public.order_payment_collection link ON link.payment_collection_id = c.id
        AND link.order_id = c.metadata->>'cart_id' AND link.deleted_at IS NULL
    JOIN public."order" o ON o.id = link.order_id AND o.deleted_at IS NULL
        AND o.metadata->>'tenant' = t AND o.currency_code = c.currency_code
    WHERE s.id = rid AND s.deleted_at IS NULL AND s.currency_code = c.currency_code
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    -- Check for active order change (blocks refund)
    has_active_change := shop.p08_order_has_active_change(ordered.id);
    IF has_active_change THEN
        PERFORM shop.reject(400);
    END IF;

    -- Check if order is canceled
    IF ordered.metadata->>'status' = 'cancelled' OR ordered.canceled_at IS NOT NULL THEN
        PERFORM shop.reject(400);
    END IF;

    -- Lock the collection
    SELECT c.* INTO collected
    FROM public.payment_session s
    JOIN public.payment_collection c ON c.id = s.payment_collection_id
        AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
        AND c.metadata->>'cart_id' = ordered.id
    JOIN public.order_payment_collection link ON link.payment_collection_id = c.id
        AND link.order_id = ordered.id AND link.deleted_at IS NULL
    WHERE s.id = rid AND s.deleted_at IS NULL AND s.currency_code = c.currency_code
        AND c.currency_code = ordered.currency_code
    FOR UPDATE OF c;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    -- Get payment details
    SELECT p.id, p.provider_id, captured.amount - refunded.amount INTO payment_id, provider, session_left
    FROM public.payment p
    CROSS JOIN LATERAL (
        SELECT sum(c.amount) AS amount FROM public.capture c
        WHERE c.payment_id = p.id AND c.deleted_at IS NULL
    ) captured
    CROSS JOIN LATERAL (
        SELECT coalesce(sum(r.amount), 0) AS amount FROM public.refund r
        WHERE r.payment_id = p.id AND r.deleted_at IS NULL AND r.status IN ('pending', 'succeeded')
    ) refunded
    WHERE p.payment_session_id = rid AND p.payment_collection_id = collected.id
        AND p.currency_code = collected.currency_code AND p.deleted_at IS NULL
        AND p.captured_at IS NOT NULL AND p.canceled_at IS NULL AND captured.amount > 0;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    -- Calculate order-level remaining refundable amount
    SELECT least((ordered.metadata->'quote'->>'total')::numeric / 100, sum(c.captured_amount))
        - coalesce(sum(c.refunded_amount), 0) INTO order_left
    FROM public.order_payment_collection link
    JOIN public.payment_collection c ON c.id = link.payment_collection_id AND c.deleted_at IS NULL
        AND c.metadata->>'tenant' = t AND c.metadata->>'cart_id' = ordered.id
        AND c.currency_code = ordered.currency_code
    WHERE link.order_id = ordered.id AND link.deleted_at IS NULL;

    -- Default refund amount to remaining session balance
    refund_amount := coalesce(refund_amount, session_left);

    -- Apply currency epsilon tolerance
    epsilon := shop.p08_currency_epsilon(collected.currency_code);
    IF refund_amount > session_left + epsilon OR refund_amount > order_left + epsilon THEN
        PERFORM shop.reject(400);
    END IF;

    -- Check idempotency key
    IF idempotency_key IS NOT NULL AND idempotency_key <> '' THEN
        -- Check for conflict: same key, different amount
        IF shop.p08_refund_idempotency_conflict(ordered.id, idempotency_key, refund_amount) THEN
            PERFORM shop.reject(400);
        END IF;

        -- Check for replay: same key, same amount
        IF shop.p08_refund_idempotency_check(ordered.id, idempotency_key, refund_amount) THEN
            -- Return existing refund without creating a new one
            SELECT r.* INTO saved FROM public.refund r
            JOIN public.payment p ON p.id = r.payment_id AND p.deleted_at IS NULL
            JOIN public.order_payment_collection link ON link.payment_collection_id = p.payment_collection_id
                AND link.order_id = ordered.id AND link.deleted_at IS NULL
            WHERE r.idempotency_key = idempotency_key
              AND r.amount = refund_amount
              AND r.deleted_at IS NULL
              AND r.status IN ('pending', 'succeeded')
            LIMIT 1;

            IF FOUND THEN
                pending := saved.status = 'pending';
                document := jsonb_build_object('refund', jsonb_build_object('id', saved.id, 'order_id', ordered.id,
                    'amount', trim_scale(saved.amount * 100), 'currency', collected.currency_code,
                    'reason', saved.note, 'created_at', saved.created_at) ||
                    CASE WHEN provider = 'pp_external' THEN jsonb_build_object('status', saved.status) ELSE '{}'::jsonb END);
                RETURN;
            END IF;
        END IF;
    END IF;

    -- Create the refund
    INSERT INTO public.refund AS r (id, payment_id, amount, raw_amount, status, note, created_by, idempotency_key)
    VALUES (shop.uid('refund_'), payment_id, refund_amount, shop.raw(refund_amount),
        CASE WHEN provider = 'pp_external' THEN 'pending' ELSE 'succeeded' END,
        COALESCE(btrim(reason), ''), who, idempotency_key)
    RETURNING * INTO saved;

    -- Create credit line for successful refunds
    IF saved.status = 'succeeded' THEN
        PERFORM shop.p08_create_credit_line(ordered.id, who, saved.id, refund_amount, COALESCE(btrim(reason), 'refund'));
    END IF;

    -- Enqueue external provider refund if needed
    IF provider = 'pp_external' THEN
        PERFORM provider_payment.enqueue('refund', saved.id, t, who, ordered.id, collected.id, rid, refund_amount);
    ELSE
        PERFORM shop.record_refund(ordered.id, collected, saved);
    END IF;

    pending := saved.status = 'pending';
    document := jsonb_build_object('refund', jsonb_build_object('id', saved.id, 'order_id', ordered.id,
        'amount', trim_scale(saved.amount * 100), 'currency', collected.currency_code,
        'reason', saved.note, 'created_at', saved.created_at) ||
        CASE WHEN provider = 'pp_external' THEN jsonb_build_object('status', saved.status) ELSE '{}'::jsonb END);
END;
$$;

-- ============================================================================
-- 6. Region-provider validation for payment sessions
-- ============================================================================

-- Check if a payment provider is enabled in a region
CREATE FUNCTION shop.p08_provider_enabled_in_region(provider_id text, region_id text)
RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.region_payment_provider rpp
        JOIN public.payment_provider pp ON pp.id = rpp.payment_provider_id
            AND pp.is_enabled AND pp.deleted_at IS NULL
        WHERE rpp.region_id = region_id
          AND rpp.payment_provider_id = provider_id
          AND rpp.deleted_at IS NULL
    )
$$;

-- ============================================================================
-- 7. Account holder support (for providers that require it)
-- ============================================================================

-- Create or reuse a payment account holder for a customer
CREATE FUNCTION shop.p08_ensure_account_holder(customer_id text, provider_id text, external_id text)
RETURNS text
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    holder_id text;
BEGIN
    -- Try to find existing holder
    SELECT ah.id INTO holder_id FROM public.payment_account_holder ah
    WHERE ah.customer_id = customer_id
      AND ah.provider_id = provider_id
      AND ah.deleted_at IS NULL
    LIMIT 1;

    IF holder_id IS NOT NULL THEN
        RETURN holder_id;
    END IF;

    -- Create new holder
    INSERT INTO public.payment_account_holder (id, customer_id, provider_id, external_id)
    VALUES (shop.uid('pah_'), customer_id, provider_id, external_id)
    RETURNING id INTO holder_id;

    RETURN holder_id;
END;
$$;

-- Replace a stale account holder (provider no longer has it)
CREATE FUNCTION shop.p08_replace_account_holder(old_holder_id text, customer_id text, provider_id text, external_id text)
RETURNS text
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    new_holder_id text;
BEGIN
    -- Delete old holder
    UPDATE public.payment_account_holder
    SET deleted_at = now()
    WHERE id = old_holder_id AND deleted_at IS NULL;

    -- Create new holder
    INSERT INTO public.payment_account_holder (id, customer_id, provider_id, external_id)
    VALUES (shop.uid('pah_'), customer_id, provider_id, external_id)
    RETURNING id INTO new_holder_id;

    RETURN new_holder_id;
END;
$$;

-- Grant execute permissions to shop role
REVOKE EXECUTE ON FUNCTION
    shop.p08_refund_idempotency_check(text,text,numeric),
    shop.p08_refund_idempotency_conflict(text,text,numeric),
    shop.p08_create_credit_line(text,text,text,numeric,text),
    shop.p08_order_has_active_change(text),
    shop.p08_currency_epsilon(text),
    shop.p08_within_epsilon(numeric,numeric,text),
    shop.p08_partial_capture(text,text,text,jsonb),
    shop.p08_refund_enhanced(text,text,text,jsonb),
    shop.p08_provider_enabled_in_region(text,text),
    shop.p08_ensure_account_holder(text,text,text),
    shop.p08_replace_account_holder(text,text,text,text)
FROM PUBLIC;
