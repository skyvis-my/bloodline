CREATE FUNCTION shop.external_payment_session(order_id text, payment_in_flight_or_captured boolean) RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.order_payment_collection link
        JOIN public.payment_session s ON s.payment_collection_id = link.payment_collection_id
        WHERE link.order_id = external_payment_session.order_id AND link.deleted_at IS NULL
          AND s.deleted_at IS NULL AND s.provider_id = 'pp_external'
          AND (NOT payment_in_flight_or_captured OR s.status IN ('pending_authorization', 'authorized', 'captured'))
    )
$$;

CREATE FUNCTION shop.payment_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_build_object('payment_session', jsonb_build_object(
        'id', s.id, 'collection_id', pc.id,
        'provider', CASE s.provider_id WHEN 'pp_system_default' THEN 'offline'
            WHEN 'pp_external' THEN 'external' ELSE s.provider_id END,
        'status', s.status, 'created_at', s.created_at, 'version', pc.metadata->'version',
        'currency', s.currency_code, 'currency_code', s.currency_code,
        'amount', trim_scale(s.amount * 100), 'captured_at', p.captured_at,
        'capture', captured.entries->0, 'captures', coalesce(captured.entries, '[]'::jsonb),
        'refunds', coalesce(refunded.entries, '[]'::jsonb)) ||
        CASE WHEN s.provider_id = 'pp_external' THEN jsonb_build_object('capture_status',
            CASE WHEN p.captured_at IS NOT NULL THEN 'succeeded' WHEN s.status = 'error' THEN 'failed'
                WHEN s.status = 'pending_authorization' THEN 'pending' END) ELSE '{}'::jsonb END)
    INTO result
    FROM public.payment_session s
    JOIN public.payment_collection pc ON pc.id = s.payment_collection_id AND pc.deleted_at IS NULL
    LEFT JOIN public.payment p ON p.payment_session_id = s.id AND p.payment_collection_id = pc.id
        AND p.deleted_at IS NULL
    CROSS JOIN LATERAL (
        SELECT jsonb_agg(jsonb_build_object('id', c.id, 'amount', trim_scale(c.amount * 100),
            'currency', p.currency_code, 'created_at', c.created_at, 'created_by', c.created_by)
            ORDER BY c.created_at, c.id) AS entries
        FROM public.capture c
        WHERE c.payment_id = p.id AND c.deleted_at IS NULL
    ) captured
    CROSS JOIN LATERAL (
        SELECT jsonb_agg(jsonb_build_object('id', r.id, 'amount', trim_scale(r.amount * 100),
            'currency', p.currency_code, 'created_at', r.created_at, 'reason', r.note, 'note', r.note) ||
            CASE WHEN s.provider_id = 'pp_external' THEN jsonb_build_object('status', r.status) ELSE '{}'::jsonb END
            ORDER BY r.created_at, r.id) AS entries
        FROM public.refund r
        WHERE r.payment_id = p.id AND r.deleted_at IS NULL
    ) refunded
    WHERE s.id = rid AND s.deleted_at IS NULL AND pc.metadata->>'tenant' = t;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN result;
END;
$$;
