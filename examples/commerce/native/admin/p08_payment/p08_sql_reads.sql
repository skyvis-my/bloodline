-- P08 Payment SQL Reads: List and detail projections for payments and payment collections.
-- All objects prefixed with p08_ to avoid collision with other lanes.

-- List admin payments with pagination (matches Medusa GET /admin/payments)
-- Returns: { payments: [...], count, offset, limit }
CREATE FUNCTION shop.p08_admin_payments_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer := 100;
    page_offset integer := 0;
    result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- Parse optional pagination from query params passed via sub_id/third_id convention
    -- For now use defaults; actual pagination params come through the Blood binding layer
    SELECT jsonb_build_object('payments', coalesce(jsonb_agg(page.payment ORDER BY page.captured_at DESC NULLS LAST, page.id DESC), '[]'::jsonb),
        'count', total.count, 'offset', page_offset, 'limit', page_limit)
    INTO result
    FROM (
        SELECT count(*) FROM public.payment p
        JOIN public.payment_collection c ON c.id = p.payment_collection_id AND c.deleted_at IS NULL
        WHERE c.metadata->>'tenant' = t AND p.deleted_at IS NULL
    ) total(count)
    CROSS JOIN LATERAL (
        SELECT jsonb_build_object(
            'id', p.id,
            'currency_code', p.currency_code,
            'amount', trim_scale(p.amount * 100),
            'captured_at', p.captured_at,
            'payment_collection_id', p.payment_collection_id,
            'payment_session_id', p.payment_session_id,
            'captures', coalesce(captures.entries, '[]'::jsonb),
            'refunds', coalesce(refunds.entries, '[]'::jsonb)
        ) AS payment, p.captured_at, p.id
        FROM public.payment p
        JOIN public.payment_collection c ON c.id = p.payment_collection_id AND c.deleted_at IS NULL
        LEFT JOIN LATERAL (
            SELECT jsonb_agg(jsonb_build_object('id', cap.id, 'amount', trim_scale(cap.amount * 100))
                ORDER BY cap.created_at, cap.id) AS entries
            FROM public.capture cap
            WHERE cap.payment_id = p.id AND cap.deleted_at IS NULL
        ) captures ON true
        LEFT JOIN LATERAL (
            SELECT jsonb_agg(jsonb_build_object('id', r.id, 'amount', trim_scale(r.amount * 100),
                'note', r.note, 'payment_id', r.payment_id,
                'refund_reason', jsonb_build_object('label', rr.label, 'code', rr.code))
                ORDER BY r.created_at, r.id) AS entries
            FROM public.refund r
            LEFT JOIN public.refund_reason rr ON rr.id = r.refund_reason_id AND rr.deleted_at IS NULL
            WHERE r.payment_id = p.id AND r.deleted_at IS NULL
        ) refunds ON true
        WHERE c.metadata->>'tenant' = t AND p.deleted_at IS NULL
        ORDER BY p.captured_at DESC NULLS LAST, p.id DESC
        LIMIT page_limit OFFSET page_offset
    ) page;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('payments', '[]'::jsonb, 'count', 0, 'offset', page_offset, 'limit', page_limit);
    END IF;
    RETURN result;
END;
$$;

-- Get single admin payment by ID (matches Medusa GET /admin/payments/:id)
-- Returns: { payment: {...} }
CREATE FUNCTION shop.p08_admin_payment_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    IF rid IS NULL OR rid !~ '^pay_[0-9a-f]{32}$' THEN
        PERFORM shop.reject(404);
    END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT jsonb_build_object('payment', jsonb_build_object(
        'id', p.id,
        'currency_code', p.currency_code,
        'amount', trim_scale(p.amount * 100),
        'captured_at', p.captured_at,
        'payment_collection_id', p.payment_collection_id,
        'payment_session_id', p.payment_session_id,
        'captures', coalesce(captures.entries, '[]'::jsonb),
        'refunds', coalesce(refunds.entries, '[]'::jsonb)
    ))
    INTO result
    FROM public.payment p
    JOIN public.payment_collection c ON c.id = p.payment_collection_id AND c.deleted_at IS NULL
    LEFT JOIN LATERAL (
        SELECT jsonb_agg(jsonb_build_object('id', cap.id, 'amount', trim_scale(cap.amount * 100))
            ORDER BY cap.created_at, cap.id) AS entries
        FROM public.capture cap
        WHERE cap.payment_id = p.id AND cap.deleted_at IS NULL
    ) captures ON true
    LEFT JOIN LATERAL (
        SELECT jsonb_agg(jsonb_build_object('id', r.id, 'amount', trim_scale(r.amount * 100),
            'note', r.note, 'payment_id', r.payment_id,
            'refund_reason', jsonb_build_object('label', rr.label, 'code', rr.code))
            ORDER BY r.created_at, r.id) AS entries
        FROM public.refund r
        LEFT JOIN public.refund_reason rr ON rr.id = r.refund_reason_id AND rr.deleted_at IS NULL
        WHERE r.payment_id = p.id AND r.deleted_at IS NULL
    ) refunds ON true
    WHERE p.id = rid AND c.metadata->>'tenant' = t AND p.deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN result;
END;
$$;

-- List payment providers (matches Medusa GET /admin/payments/payment-providers)
-- Returns: { payment_providers: [...], count, offset, limit }
CREATE FUNCTION shop.p08_admin_payment_providers_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer := 100;
    page_offset integer := 0;
    result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT jsonb_build_object('payment_providers', coalesce(jsonb_agg(page.provider ORDER BY page.id), '[]'::jsonb),
        'count', total.count, 'offset', page_offset, 'limit', page_limit)
    INTO result
    FROM (
        SELECT count(*) FROM public.payment_provider pp
        WHERE pp.is_enabled AND pp.deleted_at IS NULL
    ) total(count)
    CROSS JOIN LATERAL (
        SELECT jsonb_build_object('id', pp.id, 'is_enabled', pp.is_enabled) AS provider, pp.id
        FROM public.payment_provider pp
        WHERE pp.is_enabled AND pp.deleted_at IS NULL
        ORDER BY pp.id
        LIMIT page_limit OFFSET page_offset
    ) page;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('payment_providers', '[]'::jsonb, 'count', 0, 'offset', page_offset, 'limit', page_limit);
    END IF;
    RETURN result;
END;
$$;

-- List payment collections with pagination (matches Medusa GET /admin/payment-collections)
-- Returns: { payment_collections: [...], count, offset, limit }
CREATE FUNCTION shop.p08_admin_payment_collections_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer := 100;
    page_offset integer := 0;
    result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT jsonb_build_object('payment_collections', coalesce(jsonb_agg(page.collection ORDER BY page.created_at DESC, page.id DESC), '[]'::jsonb),
        'count', total.count, 'offset', page_offset, 'limit', page_limit)
    INTO result
    FROM (
        SELECT count(*) FROM public.payment_collection pc
        WHERE pc.metadata->>'tenant' = t AND pc.deleted_at IS NULL
    ) total(count)
    CROSS JOIN LATERAL (
        SELECT jsonb_build_object(
            'id', pc.id,
            'status', CASE WHEN net.net_amount = 0 THEN 'pending'
                           WHEN net.net_amount = pc.amount THEN 'completed' ELSE 'partially_refunded' END,
            'order_id', placed.order_id,
            'amount', trim_scale(pc.amount * 100),
            'currency_code', pc.currency_code,
            'created_at', pc.created_at,
            'captured_amount', trim_scale(coalesce(pc.captured_amount, 0) * 100),
            'refunded_amount', trim_scale(coalesce(pc.refunded_amount, 0) * 100),
            'payment_sessions', coalesce(sessions.entries, '[]'::jsonb),
            'payments', coalesce(payments.entries, '[]'::jsonb)
        ) AS collection, pc.created_at, pc.id
        FROM public.payment_collection pc
        LEFT JOIN LATERAL (
            SELECT o.id AS order_id FROM public.order_payment_collection l
            JOIN public."order" o ON o.id = l.order_id AND o.deleted_at IS NULL AND NOT o.is_draft_order
            WHERE l.payment_collection_id = pc.id AND l.deleted_at IS NULL
              AND o.metadata->>'tenant' = t
            LIMIT 1
        ) placed ON true
        CROSS JOIN LATERAL (
            SELECT coalesce(sum(coalesce(p.captured_amount, 0) - coalesce(p.refunded_amount, 0)), 0) AS net_amount
            FROM public.payment p
            WHERE p.payment_collection_id = pc.id AND p.deleted_at IS NULL
        ) net
        LEFT JOIN LATERAL (
            SELECT jsonb_agg(jsonb_build_object(
                'id', s.id,
                'provider_id', CASE s.provider_id WHEN 'pp_system_default' THEN 'offline'
                    WHEN 'pp_external' THEN 'external' ELSE s.provider_id END,
                'amount', trim_scale(s.amount * 100),
                'currency_code', s.currency_code,
                'status', s.status,
                'created_at', s.created_at
            ) ORDER BY s.created_at, s.id) AS entries
            FROM public.payment_session s
            WHERE s.payment_collection_id = pc.id AND s.deleted_at IS NULL AND s.status <> 'canceled'
        ) sessions ON true
        LEFT JOIN LATERAL (
            SELECT jsonb_agg(jsonb_build_object(
                'id', p.id,
                'session_id', p.payment_session_id,
                'amount', trim_scale(p.amount * 100),
                'currency_code', p.currency_code,
                'captured_at', p.captured_at,
                'created_at', p.created_at
            ) ORDER BY p.created_at, p.id) AS entries
            FROM public.payment p
            WHERE p.payment_collection_id = pc.id AND p.deleted_at IS NULL
        ) payments ON true
        WHERE pc.metadata->>'tenant' = t AND pc.deleted_at IS NULL
        ORDER BY pc.created_at DESC, pc.id DESC
        LIMIT page_limit OFFSET page_offset
    ) page;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('payment_collections', '[]'::jsonb, 'count', 0, 'offset', page_offset, 'limit', page_limit);
    END IF;
    RETURN result;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p08_admin_payments_list(text,text,text,text,text,jsonb),
    shop.p08_admin_payment_get(text,text,text,text,text,jsonb),
    shop.p08_admin_payment_providers_list(text,text,text,text,text,jsonb),
    shop.p08_admin_payment_collections_list(text,text,text,text,text,jsonb) FROM PUBLIC;
