-- An unquoted Store collection prices merchandise only. Retain the inputs
-- for comparison under checkout's stock, promotion and tax locks.
CREATE FUNCTION shop.merchandise_prices(held public.cart) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    merchandise jsonb;
    doc jsonb;
    tax_lines jsonb;
    inclusive boolean;
    subtotal numeric;
    amount numeric;
    savings numeric;
BEGIN
    IF held.region_id IS NULL OR held.metadata ? 'pricing_line_taxes'
       OR held.metadata#>>'{details,option_id}' IS NOT NULL
       OR coalesce(held.metadata#>>'{details,coupon}', '') <> '' THEN RETURN NULL; END IF;
    merchandise := shop.pricing_snapshot(held,shop.cart_preview_details(held),false,true);
    IF merchandise IS NULL THEN RETURN NULL; END IF;
    doc := shop.cart_get(held.metadata->>'tenant',held.metadata->>'subject',held.id,'{}')->'cart';
    IF jsonb_array_length(doc->'shipping_methods') > 0 THEN RETURN NULL; END IF;
    amount := (doc->>'total')::numeric;
    savings := (doc->>'discount_total')::numeric;
    IF amount IS NULL OR amount <= 0 OR amount <> trunc(amount) THEN RETURN NULL; END IF;
    SELECT sum((item->>'unit_price')::numeric*(item->>'quantity')::numeric),
        bool_and((item->>'is_tax_inclusive')::boolean),
        jsonb_object_agg(item->>'id',jsonb_build_object(
            'amount',CASE WHEN (item->>'is_tax_inclusive')::boolean THEN 0 ELSE (item->>'tax_total')::numeric END,
            'rate',coalesce((item#>>'{tax_lines,0,rate}')::numeric,0)*100,
            'id',item#>>'{tax_lines,0,tax_rate_id}'))
    INTO subtotal,inclusive,tax_lines FROM jsonb_array_elements(doc->'items') item;
    IF subtotal IS NULL OR amount < subtotal-savings THEN RETURN NULL; END IF;
    RETURN merchandise || jsonb_build_object('line_taxes',tax_lines,'tax_inclusive',inclusive,
        'quote',jsonb_build_object('currency',held.currency_code,'total',amount,'subtotal',subtotal,
            'discount',savings,'tax',amount-subtotal+savings,'shipping',0));
END $$;

-- Preview a regional cart without issuing a checkout quote. Never revive a
-- rejected quote or authorize external funds from an unquoted amount.
CREATE FUNCTION shop.collection_basis(held public.cart) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(held.metadata->'quote') = 'object' THEN RETURN held.metadata->'quote'; END IF;
    RETURN shop.merchandise_prices(held)->'quote';
END $$;

CREATE FUNCTION shop.disabled_system_region(t text, who text, resource text, checkout boolean)
RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce((SELECT c.region_id FROM public.cart c
        JOIN public.cart_payment_collection link ON link.cart_id = c.id AND link.deleted_at IS NULL
        JOIN public.payment_collection pc ON pc.id = link.payment_collection_id AND pc.deleted_at IS NULL
        WHERE shop.cart_access(c,t,who) AND c.completed_at IS NULL
          AND pc.metadata->'version' = c.metadata->'version'
          AND pc.metadata->>'tenant' = t AND pc.metadata->>'subject' = who
          AND CASE WHEN checkout THEN c.id = resource AND EXISTS (
              SELECT FROM public.payment_session s WHERE s.payment_collection_id = pc.id
                AND s.provider_id = 'pp_system_default' AND s.deleted_at IS NULL)
              ELSE pc.id = resource END
          AND NOT EXISTS (SELECT FROM public.region_payment_provider r JOIN public.payment_provider p
              ON p.id = r.payment_provider_id AND p.is_enabled AND p.deleted_at IS NULL
              WHERE r.region_id = c.region_id AND r.deleted_at IS NULL AND p.id IN ('pp_system_default','offline'))
        LIMIT 1),'')
$$;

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
    quoted := shop.collection_basis(cart);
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
            cart.metadata || jsonb_build_object('cart_id', cart.id,
                'merchandise', CASE WHEN jsonb_typeof(cart.metadata->'quote') IS DISTINCT FROM 'object'
                    THEN shop.merchandise_prices(cart) END))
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

CREATE FUNCTION shop.session_response(collected public.payment_collection, opened public.payment_session,
    provider text, amount_minor jsonb, session_data jsonb) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH details AS (
        SELECT jsonb_build_object('id', opened.id, 'provider_id', provider, 'status', opened.status,
            'currency_code', opened.currency_code, 'amount', amount_minor, 'data', session_data) AS doc
    )
    SELECT jsonb_build_object(
        'payment_collection', jsonb_build_object('id', collected.id, 'amount', amount_minor,
            'currency_code', collected.currency_code, 'payment_sessions', jsonb_build_array(doc)),
        'payment_session', doc || jsonb_build_object('collection_id', collected.id,
            'provider', provider, 'version', collected.metadata->'version', 'currency', opened.currency_code))
    FROM details;
$$;

CREATE FUNCTION shop.session(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    collected public.payment_collection;
    cart public.cart;
    opened public.payment_session;
    provider text := body->>'provider_id';
    stored_provider text;
    basis jsonb;
    payment_reference text := body#>>'{data,payment_reference}';
    payment_method text := body#>>'{data,payment_method}';
BEGIN
    IF rid IS NULL OR rid !~ '^paycol_[0-9a-f]{32}$' THEN
        PERFORM shop.reject(404);
    END IF;
    IF body = '{"provider_id":"pp_system_default"}'::jsonb THEN
        stored_provider := provider;
    ELSIF body = '{"provider_id":"offline","offline":true}'::jsonb THEN
        stored_provider := 'pp_system_default';
    ELSIF provider = 'external' AND jsonb_typeof(body#>'{data,payment_reference}') = 'string'
       AND payment_reference COLLATE "C" ~ '^[A-Za-z0-9_-]{1,128}$'
       AND body = jsonb_build_object('provider_id', provider, 'data',
           jsonb_build_object('payment_reference', payment_reference)) THEN
        stored_provider := 'pp_external';
    ELSIF provider = 'external' AND jsonb_typeof(body#>'{data,payment_method}') = 'string'
       AND payment_method COLLATE "C" ~ '^pm_[A-Za-z0-9_]{1,125}$'
       AND body = jsonb_build_object('provider_id', provider, 'data',
           jsonb_build_object('payment_method', payment_method)) THEN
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
    basis := CASE WHEN provider = 'pp_system_default' THEN shop.collection_basis(cart) ELSE cart.metadata->'quote' END;
    IF basis IS NULL OR collected.metadata->'version' IS DISTINCT FROM cart.metadata->'version'
       OR to_jsonb(collected.amount * 100) IS DISTINCT FROM basis->'total'
       OR collected.currency_code IS DISTINCT FROM basis->>'currency' THEN
        PERFORM shop.reject(412);
    END IF;

    IF NOT EXISTS (
        SELECT FROM public.region_payment_provider link JOIN public.payment_provider p
          ON p.id = link.payment_provider_id AND p.is_enabled AND p.deleted_at IS NULL
        WHERE link.region_id = coalesce(cart.region_id, 'reg_us')
          AND link.deleted_at IS NULL
          AND (p.id = stored_provider OR (stored_provider = 'pp_system_default' AND p.id = 'offline'))
    ) THEN
        PERFORM shop.reject(409);
    END IF;

    SELECT s.* INTO opened
    FROM public.payment_session s
    WHERE s.payment_collection_id = collected.id AND s.deleted_at IS NULL FOR UPDATE;
    -- A new Medusa selection supersedes a pending session. Offline alias retries
    -- and sessions already handed to a payment provider retain their identity.
    IF FOUND AND provider = 'pp_system_default' AND opened.provider_id = provider
       AND opened.context->>'selection_provider' = provider AND opened.status = 'pending'
       AND NOT EXISTS (SELECT FROM public.payment p WHERE p.payment_session_id = opened.id AND p.deleted_at IS NULL) THEN
        UPDATE public.payment_session SET deleted_at = now(), updated_at = now(), status = 'canceled'
        WHERE id = opened.id;
        opened := NULL;
    END IF;
    IF opened.id IS NULL THEN
        INSERT INTO public.payment_session (
            id, payment_collection_id, provider_id, currency_code, amount, raw_amount, metadata, context, status)
        VALUES (shop.uid('paysess_'), collected.id, stored_provider, collected.currency_code,
            collected.amount, collected.raw_amount, collected.metadata,
            CASE WHEN provider = 'pp_system_default' THEN jsonb_build_object('selection_provider', provider) WHEN payment_method IS NOT NULL THEN jsonb_build_object('adapter_kind', 'stripe')
                WHEN stored_provider = 'pp_external' THEN jsonb_build_object('payment_reference', payment_reference) END,
            CASE WHEN payment_method IS NOT NULL THEN 'pending_authorization' ELSE 'pending' END)
        RETURNING * INTO opened;
        IF payment_method IS NOT NULL THEN
            PERFORM provider_payment.authorize(t, who, cart.id, collected.id, opened.id, payment_method);
        END IF;
    ELSIF opened.provider_id <> stored_provider
       OR (opened.context->>'adapter_kind' = 'stripe' AND payment_method IS NULL)
       OR (payment_method IS NULL AND opened.context->>'payment_reference' IS DISTINCT FROM payment_reference) THEN
        PERFORM shop.reject(409);
    ELSIF payment_method IS NOT NULL THEN
        PERFORM provider_payment.authorize(t, who, cart.id, collected.id, opened.id, payment_method);
    END IF;

    RETURN shop.session_response(collected, opened, provider, basis->'total', '{}'::jsonb);
END;
$$;

-- Bind headerless checkout to a live Medusa system selection. Recheck the
-- exact version under the cart lock before authorizing the write. A completed
-- cart can only resolve the previous revision for Critical receipt replay.
CREATE FUNCTION shop.system_checkout_version(t text, who text, rid text, writing boolean)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    held public.cart;
    revision bigint;
BEGIN
    IF writing THEN
        SELECT * INTO held FROM public.cart c WHERE c.id=rid AND shop.cart_access(c,t,who)
            AND c.completed_at IS NULL FOR UPDATE;
    ELSE
        SELECT * INTO held FROM public.cart c WHERE c.id=rid AND shop.cart_access(c,t,who);
    END IF;
    IF held.id IS NULL THEN RETURN ''; END IF;
    revision := (held.metadata->>'version')::bigint - CASE WHEN held.completed_at IS NULL THEN 0 ELSE 1 END;
    IF EXISTS (
        SELECT FROM public.cart_payment_collection l
        JOIN public.payment_collection pc ON pc.id=l.payment_collection_id AND pc.deleted_at IS NULL
        JOIN public.payment_session s ON s.payment_collection_id=pc.id AND s.deleted_at IS NULL
        WHERE l.cart_id=rid AND l.deleted_at IS NULL
          AND pc.metadata @> jsonb_build_object('tenant',t,'subject',who,'cart_id',rid,'version',revision)
          AND pc.currency_code=held.currency_code AND pc.amount*100=coalesce(held.metadata#>>'{quote,total}',
              pc.metadata#>>'{merchandise,quote,total}')::numeric
          AND s.provider_id='pp_system_default' AND s.context->>'selection_provider'='pp_system_default'
          AND s.status='pending' AND s.currency_code=pc.currency_code AND s.amount=pc.amount
    ) THEN
        IF writing THEN
            IF EXISTS (
                SELECT FROM jsonb_array_elements_text(held.metadata#>'{details,coupons}') r(code)
                JOIN public.promotion p ON p.code=t||':'||r.code AND p.metadata#>>'{_bloodline,tenant}'=t
                WHERE p.deleted_at IS NULL AND p.used >= p."limit"
            ) THEN RETURN 'limit'; END IF;
            -- A different cart may already have consumed the campaign
            -- between applying the code and creating this collection.
            IF EXISTS (
                SELECT FROM jsonb_array_elements_text(held.metadata#>'{details,coupons}') r(code)
                JOIN public.promotion p ON p.code=t||':'||r.code AND p.metadata#>>'{_bloodline,tenant}'=t
                JOIN public.promotion_campaign_budget b ON b.campaign_id=p.campaign_id AND b.deleted_at IS NULL
                WHERE p.deleted_at IS NULL AND b.type IN ('usage','spend') AND b.used >= b."limit"
            ) THEN RETURN 'budget'; END IF;
            IF EXISTS (
                SELECT FROM public.cart_payment_collection l
                JOIN public.payment_collection pc ON pc.id=l.payment_collection_id AND pc.deleted_at IS NULL
                CROSS JOIN LATERAL jsonb_array_elements(coalesce(pc.metadata#>'{pricing_applied,offers}',
                    pc.metadata#>'{merchandise,applied,offers}')) entry
                JOIN public.promotion_campaign_budget b ON b.id=entry->>'budget_id' AND b.deleted_at IS NULL
                WHERE l.cart_id=rid AND l.deleted_at IS NULL AND pc.metadata->>'tenant'=t
                  AND pc.metadata->'version'=held.metadata->'version'
                  AND NOT shop.pricing_budget_allows(b,held.currency_code,(entry->>'discount')::numeric,entry->>'budget_key')
            ) THEN RETURN 'budget'; END IF;
        END IF;
        RETURN revision::text;
    END IF;
    RETURN '';
END $$;
