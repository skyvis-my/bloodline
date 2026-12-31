-- A partial capture leaves payment.captured_at empty until the authorization is exhausted, and the
-- closing capture stamps it, so the shop role needs write access to that column.
GRANT UPDATE (captured_at, updated_at) ON public.payment TO shop;

CREATE FUNCTION shop.record_capture(order_id text, who text, collected public.payment_collection,
    opened public.payment_session, capture_id text, requested numeric DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    recorded_payment_id text := 'pay_' || opened.id;
    authorized_major numeric := trim_scale(collected.amount);
    amount_major numeric := coalesce(requested, authorized_major);
    amount_raw jsonb := shop.raw(amount_major);
    stamped_at timestamptz := now();
    settled numeric;
    fully_captured boolean;
BEGIN
    -- One payment row carries the whole authorization and every capture hangs below it, so an
    -- additional capture reuses the row instead of colliding with its primary key.
    INSERT INTO public.payment (id, amount, raw_amount, currency_code, provider_id,
        payment_collection_id, payment_session_id)
    VALUES (recorded_payment_id, authorized_major, shop.raw(authorized_major), collected.currency_code,
        opened.provider_id, collected.id, opened.id)
    ON CONFLICT (id) DO NOTHING;

    INSERT INTO public.capture (id, amount, raw_amount, payment_id, created_by)
    VALUES (capture_id, amount_major, amount_raw, recorded_payment_id, who);

    -- The settled total is read back from live capture rows, so a collection column that lags its
    -- captures cannot push captured_amount past the authorization or hide an exhausted one.
    SELECT coalesce(sum(c.amount), 0) INTO settled
    FROM public.payment p
    JOIN public.capture c ON c.payment_id = p.id AND c.deleted_at IS NULL
    WHERE p.payment_collection_id = collected.id AND p.deleted_at IS NULL;
    fully_captured := settled >= authorized_major;

    UPDATE public.payment_session
    SET status = 'authorized', authorized_at = coalesce(opened.authorized_at, stamped_at), updated_at = stamped_at
    WHERE id = opened.id;

    UPDATE public.payment_collection
    SET status = CASE WHEN fully_captured THEN 'completed' ELSE 'partially_captured' END,
        authorized_amount = authorized_major, raw_authorized_amount = shop.raw(authorized_major),
        captured_amount = settled, raw_captured_amount = shop.raw(settled),
        completed_at = CASE WHEN fully_captured THEN coalesce(collected.completed_at, stamped_at) END,
        updated_at = stamped_at
    WHERE id = collected.id;

    IF fully_captured THEN
        UPDATE public.payment SET captured_at = stamped_at, updated_at = stamped_at
        WHERE id = recorded_payment_id;
    END IF;

    PERFORM shop.settle(order_id, 'capture', capture_id, amount_major);
END;
$$;

CREATE FUNCTION shop.capture(t text, who text, rid text, body jsonb, OUT document jsonb, OUT pending boolean)
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed record;
    collected public.payment_collection;
    opened public.payment_session;
    recorded_payment_id text := 'pay_' || rid;
    amount_major numeric;
    authorized_major numeric;
    captured_total numeric;
    remaining numeric;
    capture_id text;
BEGIN
    IF rid IS NULL OR rid !~ '^paysess_[0-9a-f]{32}$' THEN
        PERFORM shop.reject(404);
    END IF;
    -- A capture may name its amount in minor units. An omitted amount takes the remaining
    -- authorization, so every caller that sent '{}' keeps settling the whole order as before.
    IF body ? 'amount' THEN
        IF jsonb_typeof(body->'amount') IS DISTINCT FROM 'number'
            OR body->>'amount' !~ '^[1-9][0-9]{0,18}$'
            OR (body->>'amount')::numeric > 9223372036854775807 THEN
            PERFORM shop.reject(400);
        END IF;
        amount_major := trim_scale((body->>'amount')::numeric / 100);
    ELSIF body IS DISTINCT FROM '{}'::jsonb THEN
        PERFORM shop.reject(400);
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
    -- The external lane settles through the outbox, which records exactly one full-amount capture,
    -- so it keeps its single-capture rule and refuses a requested amount outright.
    IF opened.provider_id = 'pp_external' THEN
        IF amount_major IS NOT NULL OR coalesce(collected.captured_amount, 0) > 0 THEN
            PERFORM shop.reject(409);
        END IF;
        IF EXISTS (
            SELECT FROM public.payment p JOIN public.capture c ON c.payment_id = p.id AND c.deleted_at IS NULL
            WHERE p.id = recorded_payment_id AND p.payment_session_id = rid
              AND p.payment_collection_id = collected.id AND p.deleted_at IS NULL AND p.captured_at IS NOT NULL
        ) THEN
            pending := false;
            document := shop.payment_get(t, who, rid, '{}'::jsonb);
            RETURN;
        END IF;
    END IF;

    -- The ceiling is what the authorization still allows, counted from live capture rows so a stale
    -- collection column cannot widen it. Nothing left means the write already settled.
    SELECT coalesce(sum(c.amount), 0) INTO captured_total
    FROM public.payment p
    JOIN public.capture c ON c.payment_id = p.id AND c.deleted_at IS NULL
    WHERE p.payment_session_id = rid AND p.payment_collection_id = collected.id AND p.deleted_at IS NULL;
    authorized_major := trim_scale(collected.amount);
    remaining := authorized_major - captured_total;
    -- captured_total > 0 keeps an unfunded authorization (zero amount) on the refusal path below
    -- instead of reporting an empty collection as already settled.
    IF captured_total > 0 AND remaining <= 0 THEN
        pending := false;
        document := shop.payment_get(t, who, rid, '{}'::jsonb);
        RETURN;
    END IF;
    amount_major := coalesce(amount_major, remaining);

    IF collected.metadata->'version' IS DISTINCT FROM placed.metadata->'version' THEN
        PERFORM shop.reject(412);
    END IF;
    IF placed.status = 'canceled' OR coalesce(placed.metadata->>'status', '') NOT IN ('placed', 'shipped', 'delivered')
       OR collected.currency_code <> placed.currency_code OR opened.currency_code <> collected.currency_code
       OR collected.status NOT IN ('not_paid', 'awaiting', 'authorized', 'partially_captured')
       OR opened.amount <> authorized_major OR amount_major <= 0 OR amount_major > remaining
       OR to_jsonb(authorized_major * 100) IS DISTINCT FROM placed.metadata#>'{quote,total}'
       OR (opened.provider_id = 'pp_system_default' AND shop.external_payment_session(placed.id, false))
       OR EXISTS (
           SELECT FROM public.order_payment_collection link
           JOIN public.payment p ON p.payment_collection_id = link.payment_collection_id
           WHERE link.order_id = placed.id AND link.deleted_at IS NULL
             -- Further captures of this same authorization are the feature; a payment raised by any
             -- other session (including another claim on this order) still blocks the write.
             AND p.payment_session_id <> rid
       ) THEN
        PERFORM shop.reject(409);
    END IF;

    capture_id := shop.uid('paycap_');
    IF opened.provider_id = 'pp_external' THEN
        PERFORM provider_payment.enqueue('capture', capture_id, t, who, placed.id, collected.id, rid, amount_major);
        UPDATE public.payment_session SET status = 'pending_authorization', updated_at = now() WHERE id = rid;
    ELSE
        PERFORM shop.record_capture(placed.id, who, collected, opened, capture_id, amount_major);
    END IF;
    pending := opened.provider_id = 'pp_external';
    document := shop.payment_get(t, who, rid, '{}'::jsonb);
    RETURN;
END;
$$;
