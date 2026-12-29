CREATE FUNCTION shop.order_refund_collections(t text, order_id text, currency text)
RETURNS SETOF public.payment_collection
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT c.*
    FROM public.payment_collection c
    WHERE c.deleted_at IS NULL AND c.metadata->>'tenant' = t
      AND c.metadata->>'cart_id' = order_id AND c.currency_code = currency
      AND EXISTS (
          SELECT FROM public.order_payment_collection link
          WHERE link.order_id = order_refund_collections.order_id
            AND link.payment_collection_id = c.id AND link.deleted_at IS NULL
      );
$$;

CREATE FUNCTION shop.order_refund_entries(t text, refund_id text)
RETURNS TABLE (id text, created_at timestamptz, document jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH entries AS (
        SELECT coalesce(r.metadata->>'shop_order_refund_id', r.id) AS id,
            o.id AS order_id, o.currency_code, r.amount, r.note, r.created_at
        FROM public."order" o
        CROSS JOIN LATERAL shop.order_refund_collections(t, o.id, o.currency_code) c
        JOIN public.payment p ON p.payment_collection_id = c.id
            AND p.currency_code = c.currency_code AND p.deleted_at IS NULL
        JOIN public.refund r ON r.payment_id = p.id AND r.deleted_at IS NULL
            AND (p.provider_id <> 'pp_external' OR r.status = 'succeeded')
        WHERE o.deleted_at IS NULL AND o.metadata->>'tenant' = t AND NOT o.is_draft_order
          AND (refund_id IS NULL OR coalesce(r.metadata->>'shop_order_refund_id', r.id) = refund_id)
    )
    SELECT e.id, min(e.created_at), jsonb_build_object(
        'id', e.id, 'order_id', e.order_id, 'currency', e.currency_code,
        'amount', trim_scale(sum(e.amount) * 100), 'reason', e.note, 'created_at', min(e.created_at))
    FROM entries e
    GROUP BY e.id, e.order_id, e.currency_code, e.note;
$$;

CREATE FUNCTION shop.api_refunds_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('refunds',
        coalesce(jsonb_agg(page.document ORDER BY page.created_at DESC, page.id DESC), '[]'::jsonb))
    FROM (
        SELECT * FROM shop.order_refund_entries(t, NULL)
        ORDER BY created_at DESC, id DESC LIMIT 100
    ) page;
$$;

CREATE FUNCTION shop.api_refunds_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    IF rid IS NULL OR rid = '' THEN PERFORM shop.reject(404); END IF;
    SELECT entry.document INTO result FROM shop.order_refund_entries(t, rid) entry;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('refund', result);
END;
$$;

CREATE FUNCTION shop.api_refunds_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    order_id text := body->>'order_id';
    reason text := btrim(body->>'reason', E' \t\n\r\f' || chr(11));
    total_minor numeric;
    ordered public."order";
    source record;
    collected public.payment_collection;
    order_captured numeric;
    order_refunded numeric;
    remaining numeric;
    allocated numeric;
    collection_refunded numeric;
    refund_id text := shop.uid('refund_');
    entry_id text := refund_id;
    has_capture boolean := false;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['order_id', 'amount', 'reason'] <> '{}'::jsonb
        OR jsonb_typeof(body->'order_id') IS DISTINCT FROM 'string'
        OR order_id !~ '^cart_[0-9a-f]{32}$'
        OR jsonb_typeof(body->'amount') IS DISTINCT FROM 'number'
        OR body->>'amount' !~ '^[1-9][0-9]{0,18}$'
        OR jsonb_typeof(body->'reason') IS DISTINCT FROM 'string'
        OR octet_length(body->>'reason') > 512
        OR reason = '' OR reason COLLATE "C" ~ '[[:cntrl:]]' THEN
        PERFORM shop.reject(400);
    END IF;

    total_minor := (body->>'amount')::numeric;
    IF total_minor > 9223372036854775807 THEN PERFORM shop.reject(400); END IF;
    remaining := trim_scale(total_minor / 100);

    -- Capture and both refund endpoints serialize on the order before collections.
    SELECT o.* INTO ordered FROM public."order" o
    WHERE o.id = order_id AND o.deleted_at IS NULL AND NOT o.is_draft_order
      AND o.metadata->>'tenant' = t
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF EXISTS (
        SELECT FROM shop.order_refund_collections(t, ordered.id, ordered.currency_code) c
        JOIN public.payment p ON p.payment_collection_id = c.id
        WHERE p.deleted_at IS NULL AND p.provider_id = 'pp_external'
    ) THEN
        PERFORM shop.reject(409);
    END IF;

    SELECT coalesce(sum(c.captured_amount), 0), coalesce(sum(c.refunded_amount), 0)
    INTO order_captured, order_refunded
    FROM shop.order_refund_collections(t, ordered.id, ordered.currency_code) c;
    IF order_captured <= 0 THEN PERFORM shop.reject(404); END IF;

    IF ordered.status = 'canceled' OR ordered.canceled_at IS NOT NULL
        OR ordered.metadata->>'status' = 'cancelled'
        OR jsonb_typeof(ordered.metadata#>'{quote,total}') IS DISTINCT FROM 'number'
        OR remaining > least((ordered.metadata#>>'{quote,total}')::numeric / 100, order_captured)
            - order_refunded THEN
        PERFORM shop.reject(409);
    END IF;

    -- A Medusa refund belongs to a payment. Keep each allocation linked to
    -- its own payment and expose one order-level refund in the admin ledger.
    FOR source IN
        SELECT c.id AS collection_id, p.id AS payment_id, captured.amount AS captured_amount,
            refunded.amount AS refunded_amount
        FROM shop.order_refund_collections(t, ordered.id, ordered.currency_code) c
        JOIN public.payment p ON p.payment_collection_id = c.id AND p.currency_code = c.currency_code
            AND p.deleted_at IS NULL AND p.canceled_at IS NULL AND p.captured_at IS NOT NULL
        JOIN public.payment_session s ON s.id = p.payment_session_id AND s.payment_collection_id = c.id
            AND s.currency_code = c.currency_code AND s.deleted_at IS NULL
        CROSS JOIN LATERAL (
            SELECT sum(k.amount) AS amount FROM public.capture k
            WHERE k.payment_id = p.id AND k.deleted_at IS NULL
        ) captured
        CROSS JOIN LATERAL (
            SELECT coalesce(sum(r.amount), 0) AS amount FROM public.refund r
            WHERE r.payment_id = p.id AND r.deleted_at IS NULL AND r.status IN ('pending', 'succeeded')
        ) refunded
        WHERE captured.amount > 0
        ORDER BY c.id, p.captured_at, p.id
    LOOP
        has_capture := true;
        SELECT c.* INTO STRICT collected
        FROM public.payment_collection c WHERE c.id = source.collection_id FOR UPDATE;
        allocated := least(remaining, source.captured_amount - source.refunded_amount,
            coalesce(collected.captured_amount, 0) - coalesce(collected.refunded_amount, 0));
        IF allocated <= 0 THEN CONTINUE; END IF;

        INSERT INTO public.refund (id, payment_id, amount, raw_amount, status, note, created_by, metadata)
        VALUES (entry_id, source.payment_id, allocated, shop.raw(allocated), 'succeeded', reason, who,
            CASE WHEN entry_id <> refund_id THEN jsonb_build_object('shop_order_refund_id', refund_id) END);

        collection_refunded := coalesce(collected.refunded_amount, 0) + allocated;
        UPDATE public.payment_collection
        SET refunded_amount = collection_refunded, raw_refunded_amount = shop.raw(collection_refunded),
            updated_at = now()
        WHERE id = collected.id;

        PERFORM shop.settle(ordered.id, 'refund', entry_id, allocated);
        remaining := remaining - allocated;
        EXIT WHEN remaining = 0;
        entry_id := shop.uid('refund_');
    END LOOP;

    IF NOT has_capture THEN PERFORM shop.reject(404); END IF;
    IF remaining > 0 THEN PERFORM shop.reject(409); END IF;
    RETURN shop.api_refunds_get(t, who, refund_id, '', '', '{}'::jsonb);
END;
$$;

CREATE FUNCTION shop.api_get_payments(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('payment_sessions', coalesce(jsonb_agg(
        (shop.payment_get(t, who, page.id, '{}'::jsonb)->'payment_session') - 'currency_code'
        ORDER BY page.created_at DESC, page.id DESC), '[]'::jsonb))
    FROM (
        SELECT s.id, s.created_at
        FROM public.payment_session s
        JOIN public.payment_collection c ON c.id = s.payment_collection_id
            AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
        WHERE s.deleted_at IS NULL
        ORDER BY s.created_at DESC, s.id DESC LIMIT 100
    ) page;
$$;

CREATE FUNCTION shop.api_get_payments_payment_providers(t text, who text, rid text, sub_id text,
    third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.provider_list(t, who, rid, body);
$$;
