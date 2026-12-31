CREATE FUNCTION shop.orders_payment_order(t text, order_id text) RETURNS public."order"
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
BEGIN
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = order_id AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL AND NOT o.is_draft_order FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN placed;
END;
$$;

CREATE FUNCTION shop.orders_payment_lock(t text, rid text) RETURNS public.payment_collection
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    collected public.payment_collection;
    placed public."order";
    cart public.cart;
    target text;
BEGIN
    IF rid IS NULL OR rid !~ '^paycol_[0-9a-f]{32}$' THEN PERFORM shop.reject(404); END IF;

    SELECT p.metadata->>'cart_id' INTO target FROM public.payment_collection p
    WHERE p.id = rid AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL;
    IF NOT FOUND OR target IS NULL THEN PERFORM shop.reject(404); END IF;

    -- Use the order lock for settlement and the cart lock for an open checkout.
    IF EXISTS (SELECT FROM public."order" o WHERE o.id = target) THEN
        placed := shop.orders_payment_order(t, target);
    ELSE
        SELECT c.* INTO cart FROM public.cart c
        WHERE c.id = target AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF cart.completed_at IS NOT NULL THEN placed := shop.orders_payment_order(t, target); END IF;
    END IF;

    SELECT p.* INTO collected FROM public.payment_collection p
    WHERE p.id = rid AND p.metadata->>'tenant' = t AND p.metadata->>'cart_id' = target
      AND p.deleted_at IS NULL AND (
        (placed.id IS NOT NULL
         AND p.metadata->>'subject' = coalesce(placed.metadata->>'payment_subject', placed.metadata->>'subject')
         AND EXISTS (SELECT FROM public.order_payment_collection l
                     WHERE l.order_id = placed.id AND l.payment_collection_id = p.id AND l.deleted_at IS NULL))
        OR (placed.id IS NULL
            AND p.metadata->>'subject' = cart.metadata->>'subject'
            AND EXISTS (SELECT FROM public.cart_payment_collection l
                        WHERE l.cart_id = cart.id AND l.payment_collection_id = p.id AND l.deleted_at IS NULL)))
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN collected;
END;
$$;

CREATE FUNCTION shop.orders_payment_provider(provider_id text, metadata jsonb) RETURNS text
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(metadata->>'admin_provider',
        CASE provider_id WHEN 'pp_system_default' THEN 'offline'
            WHEN 'pp_external' THEN 'external' ELSE provider_id END);
$$;

CREATE FUNCTION shop.orders_payment_document(collected public.payment_collection) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('payment_collection', jsonb_build_object(
        'id', collected.id, 'cart_id', collected.metadata->>'cart_id', 'order_id', placed.id,
        'manual', coalesce(collected.metadata->'manual', 'false'::jsonb),
        'requested_by', collected.metadata->>'requested_by', 'currency', collected.currency_code,
        'amount', trim_scale(collected.amount * 100), 'created_at', collected.created_at,
        'captured_amount', trim_scale(net.amount * 100),
        'status', CASE WHEN net.amount = 0 THEN 'pending'
                       WHEN net.amount = collected.amount THEN 'completed'
                       WHEN coalesce(collected.refunded_amount, 0) > 0 THEN 'partially_refunded'
                       ELSE 'partially_captured' END,
        'payment_sessions', sessions.entries, 'payments', captures.entries, 'reversals', reversals.entries))
    FROM (SELECT coalesce(collected.captured_amount, 0) - coalesce(collected.refunded_amount, 0)) net(amount)
    LEFT JOIN LATERAL (
        SELECT o.id FROM public.order_payment_collection l
        JOIN public."order" o ON o.id = l.order_id AND o.deleted_at IS NULL AND NOT o.is_draft_order
        WHERE l.payment_collection_id = collected.id AND l.deleted_at IS NULL
          AND o.id = collected.metadata->>'cart_id' AND o.metadata->>'tenant' = collected.metadata->>'tenant'
    ) placed ON true
    CROSS JOIN LATERAL (
        SELECT coalesce(jsonb_agg(jsonb_build_object(
            'id', s.id, 'provider', shop.orders_payment_provider(s.provider_id, s.metadata),
            'provider_id', shop.orders_payment_provider(s.provider_id, s.metadata),
            'amount', trim_scale(s.amount * 100), 'currency_code', s.currency_code,
            'status', s.status, 'data', s.data, 'created_at', s.created_at)
            ORDER BY s.created_at, s.id), '[]'::jsonb) AS entries
        FROM public.payment_session s WHERE s.payment_collection_id = collected.id AND s.deleted_at IS NULL
          AND s.status <> 'canceled'
          AND NOT (net.amount = 0 AND EXISTS (
              SELECT FROM public.payment p
              JOIN public.capture c ON c.payment_id = p.id AND c.deleted_at IS NULL
              WHERE p.payment_session_id = s.id AND p.payment_collection_id = collected.id
                AND p.deleted_at IS NULL))
    ) sessions
    CROSS JOIN LATERAL (
        SELECT coalesce(jsonb_agg(jsonb_build_object(
            'id', c.id, 'session_id', p.payment_session_id, 'amount', trim_scale(c.amount * 100),
            'currency', p.currency_code, 'provider_id', shop.orders_payment_provider(p.provider_id, s.metadata),
            'created_at', c.created_at, 'captured_at', p.captured_at, 'created_by', c.created_by)
            ORDER BY c.created_at, c.id), '[]'::jsonb) AS entries
        FROM public.payment p
        JOIN public.payment_session s ON s.id = p.payment_session_id AND s.payment_collection_id = collected.id
        JOIN public.capture c ON c.payment_id = p.id AND c.deleted_at IS NULL
        WHERE p.payment_collection_id = collected.id AND p.deleted_at IS NULL
    ) captures
    CROSS JOIN LATERAL (
        SELECT coalesce(jsonb_agg(jsonb_build_object('session_id', reverse.session_id,
            'receipt', reverse.receipt, 'kind', reverse.kind, 'amount', reverse.amount,
            'currency', collected.currency_code) ORDER BY reverse.created_at, reverse.receipt),
            '[]'::jsonb) AS entries
        FROM (
            SELECT p.payment_session_id AS session_id, r.id AS receipt, 'refund' AS kind,
                trim_scale(r.amount * 100) AS amount, r.created_at
            FROM public.payment p
            JOIN public.refund r ON r.payment_id = p.id AND r.deleted_at IS NULL AND r.status = 'succeeded'
            WHERE p.payment_collection_id = collected.id AND p.deleted_at IS NULL
            UNION ALL
            SELECT s.id, s.id, 'cancel', 0, s.updated_at
            FROM public.payment_session s
            WHERE s.payment_collection_id = collected.id AND s.deleted_at IS NULL AND s.status = 'canceled'
        ) reverse
    ) reversals;
$$;

CREATE FUNCTION shop.api_payadmin_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    collected public.payment_collection;
BEGIN
    SELECT p.* INTO collected FROM public.payment_collection p
    WHERE p.id = rid AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN shop.orders_payment_document(collected);
END;
$$;

CREATE FUNCTION shop.api_payadmin_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    order_id text := body->>'order_id';
    placed public."order";
    collected public.payment_collection;
    requested_amount numeric;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - ARRAY['order_id', 'amount'] <> '{}'
       OR coalesce(order_id, '') !~ '^cart_[0-9a-f]{32}$'
       OR jsonb_typeof(body->'amount') IS DISTINCT FROM 'number'
       OR body->>'amount' !~ '^[1-9][0-9]{0,18}$'
       OR (body->>'amount')::numeric > 9223372036854775807 THEN
        PERFORM shop.reject(400);
    END IF;
    requested_amount := trim_scale((body->>'amount')::numeric / 100);
    placed := shop.orders_payment_order(t, order_id);
    IF placed.status = 'canceled' OR placed.metadata->>'status' = 'cancelled'
       OR placed.metadata#>>'{quote,total}' IS NULL
       OR requested_amount * 100 > (placed.metadata#>>'{quote,total}')::numeric
       OR EXISTS (
           SELECT FROM public.order_payment_collection l
           JOIN public.payment_collection p ON p.id = l.payment_collection_id AND p.deleted_at IS NULL
           WHERE l.order_id = placed.id AND l.deleted_at IS NULL
             AND p.metadata->>'tenant' = t AND p.metadata->>'cart_id' = placed.id
             AND (p.metadata->'manual' = 'true'::jsonb OR p.metadata->'version' = placed.metadata->'version')
       ) THEN
        PERFORM shop.reject(409);
    END IF;
    INSERT INTO public.payment_collection (id, currency_code, amount, raw_amount, metadata)
    VALUES (shop.uid('paycol_'), placed.currency_code, requested_amount, shop.raw(requested_amount),
        jsonb_build_object('tenant', t, 'cart_id', placed.id, 'manual', true, 'requested_by', who,
            'subject', coalesce(placed.metadata->>'payment_subject', placed.metadata->>'subject'),
            'version', placed.metadata->'version'))
    RETURNING * INTO collected;

    INSERT INTO public.order_payment_collection (id, order_id, payment_collection_id)
    VALUES (shop.uid('orpcol_'), placed.id, collected.id);

    PERFORM shop.event(t, who, placed.id, 'payment.collected');
    RETURN shop.orders_payment_document(collected);
END;
$$;

CREATE FUNCTION shop.orders_payment_session(collected public.payment_collection, provider text, data jsonb)
RETURNS public.payment_session LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    opened public.payment_session;
    stored_provider text := CASE provider WHEN 'offline' THEN 'pp_system_default' ELSE provider END;
BEGIN
    IF NOT EXISTS (SELECT FROM public.payment_provider p
                   WHERE p.id = stored_provider AND p.is_enabled AND p.deleted_at IS NULL) THEN
        PERFORM shop.reject(409);
    END IF;
    INSERT INTO public.payment_session (id, payment_collection_id, provider_id, currency_code,
        amount, raw_amount, metadata, data)
    VALUES (shop.uid('paysess_'), collected.id, stored_provider, collected.currency_code,
        collected.amount, collected.raw_amount, collected.metadata || jsonb_build_object('admin_provider', provider), data)
    RETURNING * INTO opened;
    RETURN opened;
END;
$$;

CREATE FUNCTION shop.api_payadmin_session(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    collected public.payment_collection;
    opened public.payment_session;
    provider text := body->>'provider_id';
    target text;
    target_version jsonb;
BEGIN
    IF rid IS NULL OR rid !~ '^paycol_[0-9a-f]{32}$' THEN PERFORM shop.reject(404); END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - ARRAY['provider_id', 'data'] <> '{}'
       OR coalesce(provider, '') NOT IN ('offline', 'pp_system_default')
       OR (body ? 'data' AND jsonb_typeof(body->'data') IS DISTINCT FROM 'object') THEN
        PERFORM shop.reject(400);
    END IF;
    collected := shop.orders_payment_lock(t, rid);
    target := collected.metadata->>'cart_id';
    SELECT o.metadata->'version' INTO target_version
    FROM public."order" o WHERE o.id = target AND o.metadata->>'tenant' = t;
    IF FOUND THEN
        IF EXISTS (SELECT FROM public."order" o WHERE o.id = target
                   AND (o.status = 'canceled' OR o.metadata->>'status' = 'cancelled')) THEN
            PERFORM shop.reject(409);
        END IF;
    ELSE
        SELECT c.metadata->'version' INTO target_version FROM public.cart c WHERE c.id = target;
    END IF;
    IF target_version IS DISTINCT FROM collected.metadata->'version' THEN PERFORM shop.reject(412); END IF;

    SELECT s.* INTO opened FROM public.payment_session s
    WHERE s.payment_collection_id = rid AND s.deleted_at IS NULL FOR UPDATE;
    IF FOUND THEN
        IF opened.status <> 'pending'
           OR shop.orders_payment_provider(opened.provider_id, opened.metadata) <> provider THEN
            PERFORM shop.reject(409);
        END IF;
    ELSE
        IF collected.status NOT IN ('not_paid', 'awaiting') THEN PERFORM shop.reject(409); END IF;
        PERFORM shop.orders_payment_session(collected, provider, coalesce(body->'data', '{}'::jsonb));
        PERFORM shop.event(t, who, target, 'payment.session');
    END IF;
    RETURN shop.orders_payment_document(collected);
END;
$$;

CREATE FUNCTION shop.orders_payment_capture(t text, who text, placed public."order",
    collected public.payment_collection, opened public.payment_session, event_kind text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    payment_id text := 'pay_' || opened.id;
    capture_id text := shop.uid('paycap_');
    captured_at timestamptz := now();
    already_captured numeric;
BEGIN
    IF opened.provider_id = 'pp_external' OR shop.external_payment_session(placed.id, false) THEN
        PERFORM shop.reject(409);
    END IF;
    IF collected.metadata->'version' IS DISTINCT FROM placed.metadata->'version' THEN
        PERFORM shop.reject(412);
    END IF;
    SELECT coalesce(sum(p.captured_amount), 0) INTO already_captured
    FROM public.order_payment_collection l
    JOIN public.payment_collection p ON p.id = l.payment_collection_id AND p.deleted_at IS NULL
    WHERE l.order_id = placed.id AND l.deleted_at IS NULL
      AND p.metadata->>'tenant' = t AND p.metadata->>'cart_id' = placed.id
      AND p.currency_code = placed.currency_code;

    IF opened.status <> 'pending' OR collected.status NOT IN ('not_paid', 'awaiting')
       OR collected.amount <= 0 OR opened.amount <> collected.amount
       OR collected.currency_code <> placed.currency_code OR opened.currency_code <> collected.currency_code
       OR (already_captured + collected.amount) * 100 > (placed.metadata#>>'{quote,total}')::numeric
       OR placed.metadata#>>'{quote,total}' IS NULL
       OR EXISTS (SELECT FROM public.payment p WHERE p.payment_session_id = opened.id AND p.deleted_at IS NULL) THEN
        PERFORM shop.reject(409);
    END IF;

    INSERT INTO public.payment (id, amount, raw_amount, currency_code, provider_id, captured_at,
        payment_collection_id, payment_session_id)
    VALUES (payment_id, collected.amount, collected.raw_amount, collected.currency_code, opened.provider_id,
        captured_at, collected.id, opened.id);

    INSERT INTO public.capture (id, amount, raw_amount, payment_id, created_by)
    VALUES (capture_id, collected.amount, collected.raw_amount, payment_id, who);

    -- The pending session records the provider hold. The collection and capture record settlement.
    UPDATE public.payment_collection p
    SET status = 'completed', authorized_amount = collected.amount, raw_authorized_amount = collected.raw_amount,
        captured_amount = collected.amount, raw_captured_amount = collected.raw_amount,
        completed_at = captured_at, updated_at = captured_at
    WHERE p.id = collected.id;

    PERFORM shop.settle(placed.id, 'capture', capture_id, collected.amount);
    PERFORM shop.event(t, who, placed.id, event_kind);
END;
$$;

CREATE FUNCTION shop.api_payadmin_paid(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    collected public.payment_collection;
    placed public."order";
    opened public.payment_session;
    provider text := body->>'provider_id';
    target_order text := body->>'order_id';
BEGIN
    IF rid IS NULL OR rid !~ '^paycol_[0-9a-f]{32}$' THEN PERFORM shop.reject(404); END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - ARRAY['order_id', 'provider_id'] <> '{}'
       OR coalesce(target_order, '') !~ '^cart_[0-9a-f]{32}$'
       OR (body ? 'provider_id' AND (provider IS NULL
           OR (provider <> 'offline' AND provider COLLATE "C" !~ '^pp_[A-Za-z0-9_-]{1,61}$')
           OR provider = 'pp_pending-auth_pending-auth')) THEN
        PERFORM shop.reject(400);
    END IF;
    collected := shop.orders_payment_lock(t, rid);
    IF collected.metadata->>'cart_id' <> target_order THEN PERFORM shop.reject(409); END IF;
    IF NOT EXISTS (SELECT FROM public.order_payment_collection l
                   WHERE l.order_id = target_order AND l.payment_collection_id = rid AND l.deleted_at IS NULL) THEN
        PERFORM shop.reject(404);
    END IF;
    placed := shop.orders_payment_order(t, target_order);
    IF placed.status = 'canceled' OR placed.metadata->>'status' = 'cancelled' THEN PERFORM shop.reject(409); END IF;
    IF coalesce(collected.captured_amount, 0) > 0 THEN RETURN shop.orders_payment_document(collected); END IF;

    SELECT s.* INTO opened FROM public.payment_session s
    WHERE s.payment_collection_id = rid AND s.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN
        opened := shop.orders_payment_session(collected, coalesce(provider, 'pp_system_default'), '{}'::jsonb);
    ELSIF (provider IS NOT NULL AND provider <> shop.orders_payment_provider(opened.provider_id, opened.metadata))
       OR opened.provider_id = 'pp_pending-auth_pending-auth' THEN
        PERFORM shop.reject(409);
    END IF;
    PERFORM shop.orders_payment_capture(t, who, placed, collected, opened, 'payment.paid');
    RETURN shop.api_payadmin_get(t, who, rid, '', '', '{}');
END;
$$;

CREATE FUNCTION shop.api_payadmin_delete(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    collected public.payment_collection;
BEGIN
    collected := shop.orders_payment_lock(t, rid);
    IF coalesce(collected.captured_amount, 0) > 0 OR EXISTS (
        SELECT FROM public.payment p WHERE p.payment_collection_id = rid AND p.deleted_at IS NULL
    ) OR EXISTS (
        SELECT FROM public.payment_session s WHERE s.payment_collection_id = rid AND s.deleted_at IS NULL
          AND s.provider_id = 'pp_external' AND s.status = 'pending_authorization'
    ) THEN PERFORM shop.reject(409); END IF;

    UPDATE public.payment_session s SET deleted_at = now(), updated_at = now()
    WHERE s.payment_collection_id = rid AND s.deleted_at IS NULL;
    UPDATE public.payment_collection p SET deleted_at = now(), updated_at = now() WHERE p.id = rid;
    PERFORM shop.event(t, who, collected.metadata->>'cart_id', 'payment.deleted');
    RETURN jsonb_build_object('id', rid, 'object', 'payment-collection', 'deleted', true);
END;
$$;

CREATE FUNCTION shop.api_payadmin_authorize(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    session_id text := body->>'payment_session_id';
    collection_id text;
    placed public."order";
    collected public.payment_collection;
    opened public.payment_session;
    net_captured numeric;
BEGIN
    IF rid IS NULL OR rid !~ '^cart_[0-9a-f]{32}$' THEN PERFORM shop.reject(404); END IF;
    IF coalesce(session_id, '') !~ '^paysess_[0-9a-f]{32}$'
       OR body IS DISTINCT FROM jsonb_build_object('payment_session_id', session_id) THEN
        PERFORM shop.reject(400);
    END IF;
    placed := shop.orders_payment_order(t, rid);
    SELECT p.id INTO collection_id FROM public.payment_session s
    JOIN public.payment_collection p ON p.id = s.payment_collection_id AND p.deleted_at IS NULL
    JOIN public.order_payment_collection l ON l.payment_collection_id = p.id AND l.deleted_at IS NULL
    WHERE s.id = session_id AND s.deleted_at IS NULL AND l.order_id = placed.id
      AND p.metadata->>'tenant' = t AND p.metadata->>'cart_id' = placed.id;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    collected := shop.orders_payment_lock(t, collection_id);
    SELECT s.* INTO opened FROM public.payment_session s
    WHERE s.id = session_id AND s.payment_collection_id = collected.id AND s.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF placed.status = 'canceled' OR placed.metadata->>'status' = 'cancelled' THEN PERFORM shop.reject(409); END IF;

    IF NOT EXISTS (
        SELECT FROM public.payment p JOIN public.capture c ON c.payment_id = p.id AND c.deleted_at IS NULL
        WHERE p.payment_collection_id = collected.id AND p.payment_session_id = opened.id AND p.deleted_at IS NULL
    ) THEN
        IF opened.provider_id <> 'pp_system_default' THEN PERFORM shop.reject(409); END IF;
        PERFORM shop.orders_payment_capture(t, who, placed, collected, opened, 'payment.authorized');
    END IF;

    SELECT coalesce(sum(coalesce(p.captured_amount, 0) - coalesce(p.refunded_amount, 0)), 0) INTO net_captured
    FROM public.order_payment_collection l
    JOIN public.payment_collection p ON p.id = l.payment_collection_id AND p.deleted_at IS NULL
    WHERE l.order_id = placed.id AND l.deleted_at IS NULL
      AND p.metadata->>'tenant' = t AND p.metadata->>'cart_id' = placed.id
      AND p.currency_code = placed.currency_code;
    RETURN jsonb_build_object('order', shop.order_document(placed, true), 'is_authorized',
        coalesce(net_captured * 100 >= (placed.metadata#>>'{quote,total}')::numeric, false));
END;
$$;

GRANT UPDATE (deleted_at) ON public.payment_collection, public.payment_session TO shop;
