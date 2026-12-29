CREATE FUNCTION shop.record_refund(order_id text, collected public.payment_collection, saved public.refund) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    refunded numeric := coalesce(collected.refunded_amount, 0) + saved.amount;
BEGIN
    UPDATE public.payment_collection
    SET refunded_amount = refunded, raw_refunded_amount = shop.raw(refunded), updated_at = now()
    WHERE id = collected.id;

    PERFORM shop.settle(order_id, 'refund', saved.id, saved.amount);
END;
$$;

CREATE FUNCTION shop.refund(t text, who text, rid text, body jsonb, OUT document jsonb, OUT pending boolean)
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
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    IF body - ARRAY['amount', 'reason'] <> '{}'
        OR jsonb_typeof(body->'reason') IS DISTINCT FROM 'string'
        OR octet_length(reason) > 512 OR btrim(reason) = ''
        OR btrim(reason) COLLATE "C" ~ '[[:cntrl:]]' THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'amount' THEN
        IF jsonb_typeof(body->'amount') IS DISTINCT FROM 'number'
            OR body->>'amount' !~ '^[1-9][0-9]{0,18}$' THEN
            PERFORM shop.reject(400);
        END IF;
        refund_amount := (body->>'amount')::numeric;
        IF refund_amount > 9223372036854775807 THEN PERFORM shop.reject(400); END IF;
        refund_amount := trim_scale(refund_amount / 100);
    END IF;

    -- Capture and refund serialize on the order before locking a collection.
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

    SELECT least((ordered.metadata->'quote'->>'total')::numeric / 100, sum(c.captured_amount))
        - coalesce(sum(c.refunded_amount), 0) INTO order_left
    FROM public.order_payment_collection link
    JOIN public.payment_collection c ON c.id = link.payment_collection_id AND c.deleted_at IS NULL
        AND c.metadata->>'tenant' = t AND c.metadata->>'cart_id' = ordered.id
        AND c.currency_code = ordered.currency_code
    WHERE link.order_id = ordered.id AND link.deleted_at IS NULL;

    refund_amount := coalesce(refund_amount, session_left);
    IF ordered.metadata->>'status' = 'cancelled' OR ordered.canceled_at IS NOT NULL
        OR ordered.metadata->'quote'->>'total' IS NULL OR refund_amount <= 0
        OR refund_amount > session_left OR refund_amount > order_left
        OR refund_amount > coalesce(collected.captured_amount, 0) - coalesce(collected.refunded_amount, 0) THEN
        PERFORM shop.reject(409);
    END IF;

    INSERT INTO public.refund AS r (id, payment_id, amount, raw_amount, status, note, created_by)
    VALUES (shop.uid('refund_'), payment_id, refund_amount, shop.raw(refund_amount),
        CASE WHEN provider = 'pp_external' THEN 'pending' ELSE 'succeeded' END, btrim(reason), who)
    RETURNING * INTO saved;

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
