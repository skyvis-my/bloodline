CREATE FUNCTION shop.record_capture(order_id text, who text, collected public.payment_collection,
    opened public.payment_session, capture_id text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    recorded_payment_id text := 'pay_' || opened.id;
    amount_major numeric := trim_scale(collected.amount);
    amount_raw jsonb := shop.raw(amount_major);
    captured_at timestamptz := now();
BEGIN
    INSERT INTO public.payment (id, amount, raw_amount, currency_code, provider_id, captured_at,
        payment_collection_id, payment_session_id)
    VALUES (recorded_payment_id, amount_major, amount_raw, collected.currency_code, opened.provider_id,
        captured_at, collected.id, opened.id);

    INSERT INTO public.capture (id, amount, raw_amount, payment_id, created_by)
    VALUES (capture_id, amount_major, amount_raw, recorded_payment_id, who);

    UPDATE public.payment_session
    SET status = 'authorized', authorized_at = coalesce(opened.authorized_at, captured_at), updated_at = captured_at
    WHERE id = opened.id;

    UPDATE public.payment_collection
    SET status = 'completed', authorized_amount = amount_major, raw_authorized_amount = amount_raw,
        captured_amount = amount_major, raw_captured_amount = amount_raw, completed_at = captured_at,
        updated_at = captured_at
    WHERE id = collected.id;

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
    capture_id text;
BEGIN
    IF rid IS NULL OR rid !~ '^paysess_[0-9a-f]{32}$' THEN
        PERFORM shop.reject(404);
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
    IF EXISTS (
        SELECT FROM public.payment p JOIN public.capture c ON c.payment_id = p.id AND c.deleted_at IS NULL
        WHERE p.id = recorded_payment_id AND p.payment_session_id = rid AND p.payment_collection_id = collected.id
          AND p.deleted_at IS NULL AND p.captured_at IS NOT NULL
    ) THEN
        pending := false;
        document := shop.payment_get(t, who, rid, '{}'::jsonb);
        RETURN;
    END IF;

    IF collected.metadata->'version' IS DISTINCT FROM placed.metadata->'version' THEN
        PERFORM shop.reject(412);
    END IF;
    amount_major := trim_scale(collected.amount);
    IF placed.status = 'canceled' OR coalesce(placed.metadata->>'status', '') NOT IN ('placed', 'shipped', 'delivered')
       OR collected.status NOT IN ('not_paid', 'awaiting', 'authorized')
       OR coalesce(collected.captured_amount, 0) <> 0
       OR collected.currency_code <> placed.currency_code OR opened.currency_code <> collected.currency_code
       OR opened.amount <> amount_major OR amount_major <= 0
       OR to_jsonb(amount_major * 100) IS DISTINCT FROM placed.metadata#>'{quote,total}'
       OR (opened.provider_id = 'pp_system_default' AND shop.external_payment_session(placed.id, false))
       OR EXISTS (
           SELECT FROM public.order_payment_collection link
           JOIN public.payment p ON p.payment_collection_id = link.payment_collection_id
           WHERE link.order_id = placed.id AND link.deleted_at IS NULL
       ) THEN
        PERFORM shop.reject(409);
    END IF;

    capture_id := shop.uid('paycap_');
    IF opened.provider_id = 'pp_external' THEN
        PERFORM provider_payment.enqueue('capture', capture_id, t, who, placed.id, collected.id, rid, amount_major);
        UPDATE public.payment_session SET status = 'pending_authorization', updated_at = now() WHERE id = rid;
    ELSE
        PERFORM shop.record_capture(placed.id, who, collected, opened, capture_id);
    END IF;
    pending := opened.provider_id = 'pp_external';
    document := shop.payment_get(t, who, rid, '{}'::jsonb);
    RETURN;
END;
$$;
