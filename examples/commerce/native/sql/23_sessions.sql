CREATE FUNCTION shop.collection(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    cart_id text := body->>'cart_id';
    cart public.cart;
    quoted jsonb;
    price numeric;
    collected public.payment_collection;
    sessions jsonb;
BEGIN
    IF cart_id IS NULL OR cart_id !~ '^cart_[0-9a-f]{32}$'
        OR body IS DISTINCT FROM jsonb_build_object('cart_id', cart_id) THEN
        PERFORM shop.reject(400);
    END IF;

    cart := shop.owned(t, who, cart_id);
    quoted := cart.metadata->'quote';
    IF quoted->>'total' IS NULL OR quoted->>'currency' IS NULL THEN
        PERFORM shop.reject(412);
    END IF;

    -- The cart lock serializes collection and session creation for a quote.
    SELECT p.* INTO collected
    FROM public.payment_collection p
    JOIN public.cart_payment_collection link ON link.payment_collection_id = p.id
    WHERE link.cart_id = cart.id AND link.deleted_at IS NULL AND p.deleted_at IS NULL
      AND p.metadata->>'tenant' = t AND p.metadata->>'subject' = who
      AND p.metadata->'version' = cart.metadata->'version';

    IF NOT FOUND THEN
        price := trim_scale((quoted->>'total')::numeric / 100);
        INSERT INTO public.payment_collection (id, currency_code, amount, raw_amount, metadata)
        VALUES (shop.uid('paycol_'), quoted->>'currency', price, shop.raw(price),
            cart.metadata || jsonb_build_object('cart_id', cart.id))
        RETURNING * INTO collected;

        INSERT INTO public.cart_payment_collection (id, cart_id, payment_collection_id)
        VALUES (collected.id, cart.id, collected.id);
    END IF;

    SELECT coalesce(jsonb_agg(jsonb_build_object('provider',
        CASE s.provider_id WHEN 'pp_external' THEN 'external' ELSE 'offline' END, 'status', s.status)
        ORDER BY s.id), '[]'::jsonb) INTO sessions
    FROM public.payment_session s
    WHERE s.payment_collection_id = collected.id AND s.deleted_at IS NULL
      AND s.provider_id IN ('pp_system_default', 'pp_external');

    RETURN jsonb_build_object('payment_collection', jsonb_build_object(
        'id', collected.id, 'cart_id', cart.id, 'version', collected.metadata->'version',
        'amount_minor', trim_scale(collected.amount * 100), 'amount', trim_scale(collected.amount * 100),
        'currency', collected.currency_code, 'currency_code', collected.currency_code, 'sessions', sessions));
END;
$$;

CREATE FUNCTION shop.session(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    collected public.payment_collection;
    cart public.cart;
    opened public.payment_session;
    session_doc jsonb;
    provider text := body->>'provider_id';
    stored_provider text;
    payment_reference text := body#>>'{data,payment_reference}';
BEGIN
    IF rid IS NULL OR rid !~ '^paycol_[0-9a-f]{32}$' THEN
        PERFORM shop.reject(404);
    END IF;
    IF body = '{"provider_id":"offline","offline":true}'::jsonb THEN
        stored_provider := 'pp_system_default';
    ELSIF provider = 'external' AND jsonb_typeof(body#>'{data,payment_reference}') = 'string'
       AND payment_reference COLLATE "C" ~ '^[A-Za-z0-9_-]{1,128}$'
       AND body = jsonb_build_object('provider_id', provider, 'data',
           jsonb_build_object('payment_reference', payment_reference)) THEN
        stored_provider := 'pp_external';
    ELSE
        PERFORM shop.reject(400);
    END IF;

    SELECT p.* INTO collected
    FROM public.payment_collection p
    JOIN public.cart_payment_collection link ON link.payment_collection_id = p.id
        AND link.cart_id = p.metadata->>'cart_id' AND link.deleted_at IS NULL
    WHERE p.id = rid AND p.deleted_at IS NULL
      AND p.metadata->>'tenant' = t AND p.metadata->>'subject' = who;
    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    cart := shop.owned(t, who, collected.metadata->>'cart_id');
    IF collected.metadata->'version' IS DISTINCT FROM cart.metadata->'version' THEN
        PERFORM shop.reject(412);
    END IF;

    IF stored_provider = 'pp_external' AND NOT EXISTS (
        SELECT FROM public.region_payment_provider link JOIN public.payment_provider p
          ON p.id = link.payment_provider_id AND p.is_enabled AND p.deleted_at IS NULL
        WHERE link.region_id = coalesce(cart.region_id, 'reg_us')
          AND link.deleted_at IS NULL AND p.id = stored_provider
    ) THEN
        PERFORM shop.reject(409);
    END IF;

    SELECT s.* INTO opened
    FROM public.payment_session s
    WHERE s.payment_collection_id = collected.id AND s.deleted_at IS NULL;
    IF NOT FOUND THEN
        INSERT INTO public.payment_session (
            id, payment_collection_id, provider_id, currency_code, amount, raw_amount, metadata, context)
        VALUES (shop.uid('paysess_'), collected.id, stored_provider, collected.currency_code,
            collected.amount, collected.raw_amount, collected.metadata,
            CASE WHEN stored_provider = 'pp_external'
                THEN jsonb_build_object('payment_reference', payment_reference) END)
        RETURNING * INTO opened;
    ELSIF opened.provider_id <> stored_provider
       OR opened.context->>'payment_reference' IS DISTINCT FROM payment_reference THEN
        PERFORM shop.reject(409);
    END IF;

    session_doc := jsonb_build_object('id', opened.id, 'provider_id', provider, 'status', opened.status,
        'currency_code', opened.currency_code, 'amount', opened.amount, 'data', '{}'::jsonb);
    RETURN jsonb_build_object(
        'payment_collection', jsonb_build_object('id', collected.id, 'amount', collected.amount,
            'currency_code', collected.currency_code, 'payment_sessions', jsonb_build_array(session_doc)),
        'payment_session', session_doc || jsonb_build_object('collection_id', collected.id,
            'provider', provider, 'version', collected.metadata->'version', 'currency', opened.currency_code,
            'amount', trim_scale(opened.amount * 100)));
END;
$$;
