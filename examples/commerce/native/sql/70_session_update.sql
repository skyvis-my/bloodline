CREATE FUNCTION shop.session_update(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    session_id text := body->>'session_id';
    client_patch jsonb := coalesce(body->'client_data', body->'data');
    cart_id text;
    cart public.cart;
    collected public.payment_collection;
    opened public.payment_session;
    session_doc jsonb;
BEGIN
    IF rid IS NULL OR rid !~ '^paycol_[0-9a-f]{32}$'
       OR session_id IS NULL OR session_id !~ '^paysess_[0-9a-f]{32}$' THEN
        PERFORM shop.reject(404);
    END IF;
    IF jsonb_typeof(client_patch) IS DISTINCT FROM 'object'
       OR body IS DISTINCT FROM jsonb_build_object(
           'session_id', session_id, CASE WHEN body ? 'client_data' THEN 'client_data' ELSE 'data' END,
           client_patch) THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT p.metadata->>'cart_id' INTO cart_id
    FROM public.payment_collection p
    JOIN public.cart_payment_collection link ON link.payment_collection_id = p.id
        AND link.cart_id = p.metadata->>'cart_id' AND link.deleted_at IS NULL
    WHERE p.id = rid AND p.deleted_at IS NULL
      AND p.metadata->>'tenant' = t AND p.metadata->>'subject' = who;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    cart := shop.owned(t, who, cart_id);
    SELECT p.* INTO collected
    FROM public.payment_collection p
    JOIN public.cart_payment_collection link ON link.payment_collection_id = p.id
        AND link.cart_id = cart.id AND link.deleted_at IS NULL
    WHERE p.id = rid AND p.deleted_at IS NULL AND p.metadata->>'cart_id' = cart.id
      AND p.metadata->>'tenant' = t AND p.metadata->>'subject' = who
    FOR UPDATE OF p;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT s.* INTO opened FROM public.payment_session s
    WHERE s.id = session_id AND s.payment_collection_id = collected.id AND s.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF collected.metadata->'version' IS DISTINCT FROM cart.metadata->'version'
       OR to_jsonb(collected.amount * 100) IS DISTINCT FROM cart.metadata#>'{quote,total}'
       OR collected.currency_code IS DISTINCT FROM cart.metadata#>>'{quote,currency}' THEN
        PERFORM shop.reject(412);
    END IF;
    IF opened.status = 'pending_authorization' THEN
        PERFORM shop.reject(400);
    END IF;
    IF collected.status NOT IN ('not_paid', 'awaiting') OR opened.status <> 'pending'
       OR opened.authorized_at IS NOT NULL OR opened.provider_id <> 'pp_system_default'
       OR opened.amount <> collected.amount OR opened.currency_code <> collected.currency_code
       OR EXISTS (SELECT FROM public.payment p WHERE p.payment_session_id = opened.id
           AND p.deleted_at IS NULL) THEN
        PERFORM shop.reject(409);
    END IF;

    UPDATE public.payment_session AS s
    SET data = jsonb_set(s.data, '{client}',
        CASE WHEN jsonb_typeof(s.data->'client') = 'object'
            THEN s.data->'client' || client_patch ELSE client_patch END),
        updated_at = now()
    WHERE s.id = opened.id
    RETURNING s.* INTO opened;

    session_doc := jsonb_build_object('id', opened.id, 'provider_id', 'offline', 'status', opened.status,
        'currency_code', opened.currency_code, 'amount', opened.amount,
        'data', jsonb_build_object('client', opened.data->'client'));
    RETURN jsonb_build_object(
        'payment_collection', jsonb_build_object('id', collected.id, 'amount', collected.amount,
            'currency_code', collected.currency_code, 'payment_sessions', jsonb_build_array(session_doc)),
        'payment_session', session_doc || jsonb_build_object('collection_id', collected.id,
            'provider', 'offline', 'version', collected.metadata->'version', 'currency', opened.currency_code,
            'amount', trim_scale(opened.amount * 100)));
END;
$$;
