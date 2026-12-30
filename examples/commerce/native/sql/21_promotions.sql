-- Cart previews calculate only merchandise discounts. Quoting still confirms
-- requested codes and includes tax and shipping before checkout.
CREATE FUNCTION shop.cart_promotion_preview(held public.cart, shipping_method jsonb DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    t text := held.metadata->>'tenant';
    destination text;
    area text;
    facts jsonb;
    identity jsonb;
    subtotal numeric;
    lines jsonb;
    customer_aliases jsonb;
    customer_email text;
    groups jsonb;
    applied jsonb;
    codes jsonb := coalesce(held.metadata->'promo_codes', '[]'::jsonb);
BEGIN
    IF codes = '[]'::jsonb AND NOT EXISTS (
        SELECT FROM public.promotion p WHERE p.is_automatic
            AND p.status = 'active' AND p.deleted_at IS NULL AND p.metadata #>> '{_bloodline,tenant}' = t
    ) THEN RETURN NULL; END IF;

    SELECT a.country_code INTO destination FROM public.cart_address a
    WHERE a.id = held.shipping_address_id AND a.deleted_at IS NULL;
    area := shop.cart_price_region(held);
    groups := shop.cart_price_audiences(held);
    SELECT jsonb_agg(jsonb_build_object('id', l.id, 'quantity', l.quantity, 'amount', price.amount * 100,
               'inclusive', price.inclusive, 'included_rate', CASE WHEN price.inclusive AND destination IS NOT NULL AND NOT EXISTS (
                   SELECT FROM shop.store_regions(t) r WHERE r.id = held.region_id AND NOT r.automatic_taxes)
                   THEN (SELECT rate FROM shop.pricing_tax_line_rate(t, destination,
                       held.metadata#>>'{details,province}', p.id)) END,
               'discountable', l.is_discountable AND p.discountable, 'facts', shop.pricing_item_facts(t, p))),
        sum(l.quantity * price.amount * 100)
    INTO lines, subtotal
    FROM public.cart_line_item l
    JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = t
        AND p.status = 'published' AND p.deleted_at IS NULL
    JOIN public.product_variant v ON v.id = l.variant_id AND v.product_id = p.id AND v.deleted_at IS NULL
    CROSS JOIN LATERAL shop.cart_line_price(held, v.id, l.quantity, area, groups) price
    WHERE l.cart_id = held.id AND l.deleted_at IS NULL AND l.quantity > 0
    HAVING count(price.amount) = (
        SELECT count(*) FROM public.cart_line_item WHERE cart_id = held.id AND deleted_at IS NULL
    );
    IF subtotal IS NULL OR subtotal <= 0 THEN RETURN NULL; END IF;

    SELECT jsonb_build_array(c.id, c.metadata->>'subject', shop.pricing_rules_external(t, c.id)), c.email
    INTO customer_aliases, customer_email
    FROM public.customer c WHERE c.id = held.customer_id AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t;
    facts := jsonb_strip_nulls(jsonb_build_object('customer', customer_aliases,
        'customer_group', CASE WHEN customer_aliases IS NOT NULL THEN groups END,
        'region', coalesce((SELECT jsonb_build_array(r.id, r.metadata->>'external_id')
            FROM public.region r WHERE r.id = area AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL),
            CASE WHEN held.region_id IS NULL AND area IS NOT NULL THEN jsonb_build_array(area) END),
        'sales_channel', (SELECT jsonb_build_array(c.id, c.metadata->>'external_id', shop.pricing_rules_external(t, c.id))
            FROM public.sales_channel c
            WHERE c.id = held.sales_channel_id AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t),
        'country', CASE WHEN destination IS NOT NULL THEN jsonb_build_array(destination) END,
        'currency_code', jsonb_build_array(held.currency_code)));
    identity := jsonb_build_object('customer_id', customer_aliases->>0,
        'email', lower(btrim(coalesce(customer_email, held.email))));

    IF shipping_method IS NOT NULL THEN
        SELECT offer.applied INTO applied
        FROM public.promotion p
        JOIN public.promotion_application_method m ON m.promotion_id = p.id
            AND m.deleted_at IS NULL AND m.target_type = 'shipping_methods'
        CROSS JOIN LATERAL (
            SELECT shop.pricing_offer(t, p, held.currency_code, facts, identity, lines, subtotal,
                shipping_method->>'id', (shipping_method->>'amount')::numeric) AS applied OFFSET 0
        ) offer
        WHERE p.status = 'active' AND p.deleted_at IS NULL AND p.metadata #>> '{_bloodline,tenant}' = t
            AND (p.is_automatic OR codes ? (p.metadata #>> '{_bloodline,code}'))
            AND (offer.applied->>'shipping_discount')::numeric > 0
        ORDER BY (offer.applied->>'shipping_discount')::numeric DESC, p.code COLLATE "C" LIMIT 1;
        RETURN applied;
    END IF;
    IF codes <> '[]'::jsonb THEN
        applied := shop.pricing_stack(held, '{}'::jsonb, area, codes, facts, identity, lines, subtotal, true);
        RETURN CASE WHEN (applied->>'discount')::numeric > 0 THEN applied END;
    END IF;

    SELECT offer.applied INTO applied
    FROM public.promotion p
    JOIN public.promotion_application_method method ON method.promotion_id = p.id
        AND method.deleted_at IS NULL AND method.target_type IN ('items','order')
    CROSS JOIN LATERAL (
        SELECT shop.pricing_offer(t, p, held.currency_code, facts, identity, lines, subtotal, NULL, 0)
            AS applied OFFSET 0
    ) offer
    WHERE p.is_automatic AND p.status = 'active'
        AND p.deleted_at IS NULL AND p.metadata #>> '{_bloodline,tenant}' = t
        AND (offer.applied->>'discount')::numeric > 0
    ORDER BY (offer.applied->>'discount')::numeric DESC, p.code COLLATE "C", p.id COLLATE "C"
    LIMIT 1;
    RETURN applied;
END;
$$;

CREATE FUNCTION shop.cart_promotion_adjustments(t text, line_key text, applied jsonb, included_rate numeric) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    RETURN (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'id', 'caliadj_' || line_key || '_' || coalesce(entry->>'promotion_id', entry->>'code'),
        'code', entry->>'code', 'is_tax_inclusive', entry->'is_tax_inclusive',
        -- Percentage savings include the item's tax. Report the adjustment
        -- before tax when the promotion itself is tax exclusive.
        'amount', CASE WHEN included_rate > 0 AND entry->>'method_type' = 'percentage'
            AND entry->>'is_tax_inclusive' = 'false'
            THEN (entry->'line_discounts'->>line_key)::numeric * 100 / (100 + included_rate)
            ELSE coalesce((entry->'adjustments'->>line_key)::numeric, (entry->'line_discounts'->>line_key)::numeric) END,
        'promotion_id', shop.pricing_rules_external(t, entry->>'promotion_id'))) ORDER BY position), '[]'::jsonb)
    FROM jsonb_array_elements(coalesce(applied->'offers', jsonb_build_array(applied)))
         WITH ORDINALITY AS offers(entry, position)
    WHERE (entry->'line_discounts'->>line_key)::numeric > 0);
END;
$$;

CREATE FUNCTION shop.cart_change_promotion_codes(t text, who text, rid text, change text, raw jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    requested jsonb := shop.pricing_coupon_codes(jsonb_build_object('coupons', raw));
    held public.cart;
    saved jsonb;
    details jsonb;
    next_codes jsonb;
    eligible jsonb;
    applied jsonb;
    invalid_code text;
    changed public.cart;
BEGIN
    held := shop.owned(t, who, rid);
    details := held.metadata->'details';
    saved := CASE WHEN jsonb_typeof(held.metadata->'quote') = 'object' THEN
        coalesce(details->'coupons', CASE WHEN details->>'coupon' <> '' THEN jsonb_build_array(details->'coupon') END)
        ELSE held.metadata->'promo_codes' END;
    saved := coalesce(saved, '[]'::jsonb);
    IF change IN ('add','replace') THEN
        SELECT code INTO invalid_code FROM jsonb_array_elements_text(requested) r(code)
        WHERE code <> 'SAVE10' AND NOT EXISTS (
            SELECT FROM public.promotion p WHERE p.code = t || ':' || r.code AND p.deleted_at IS NULL
                AND p.metadata #>> '{_bloodline,tenant}' = t
        ) LIMIT 1;
        IF FOUND THEN
            PERFORM shop.api_error(400, 'invalid_data', 'The promotion code ' || invalid_code || ' is invalid');
        END IF;
    END IF;
    CASE change
        WHEN 'replace' THEN next_codes := requested;
        WHEN 'add' THEN
            SELECT saved || coalesce(jsonb_agg(code ORDER BY position), '[]'::jsonb) INTO next_codes
            FROM jsonb_array_elements_text(requested) WITH ORDINALITY AS r(code, position) WHERE NOT saved ? code;
        WHEN 'remove' THEN
            SELECT coalesce(jsonb_agg(code ORDER BY position), '[]'::jsonb) INTO next_codes
            FROM jsonb_array_elements_text(saved) WITH ORDINALITY AS s(code, position) WHERE NOT requested ? code;
        ELSE PERFORM shop.reject(400);
    END CASE;
    IF jsonb_array_length(next_codes) > 16 THEN PERFORM shop.reject(400); END IF;
    IF next_codes = saved THEN RETURN shop.cart_get(t, who, rid, '{}'::jsonb); END IF;

    PERFORM provider_payment.protect_authorization_quote(t, ARRAY[rid]);
    held.metadata := held.metadata || jsonb_build_object('promo_codes', next_codes);
    IF jsonb_typeof(held.metadata->'quote') = 'object' THEN
        applied := shop.cart_promotion_rows(t, shop.cart_promotion_preview(held));
        SELECT coalesce(jsonb_agg(code ORDER BY position), '[]'::jsonb) INTO eligible
        FROM jsonb_array_elements_text(next_codes) WITH ORDINALITY AS r(code, position)
        WHERE applied @> jsonb_build_array(jsonb_build_object('code', code)) OR EXISTS (
            SELECT FROM public.promotion p JOIN public.promotion_application_method m
                ON m.promotion_id = p.id AND m.deleted_at IS NULL AND m.target_type = 'shipping_methods'
            WHERE p.code = t || ':' || r.code AND p.deleted_at IS NULL
                AND p.metadata #>> '{_bloodline,tenant}' = t
        );
        UPDATE public.cart SET metadata = held.metadata WHERE id = rid;
        RETURN shop.quote(t, who, rid, (details - 'coupon') || jsonb_build_object('coupons', eligible));
    END IF;
    IF jsonb_typeof(details) = 'object' THEN
        held.metadata := held.metadata || jsonb_build_object('details',
            (details - 'coupon') || jsonb_build_object('coupons', next_codes));
    END IF;
    UPDATE public.cart SET metadata = held.metadata || jsonb_build_object('quote', NULL,
            'version', (held.metadata->>'version')::bigint + 1), updated_at = statement_timestamp()
    WHERE id = rid RETURNING * INTO changed;
    -- Keep the previous session bound to its old version. Recreate only
    -- the collection, leaving provider selection to the client.
    IF shop.cart_current_collection(held, t, who) IS NOT NULL
       AND shop.cart_collection_amount(t, who, changed) IS NOT NULL THEN
        PERFORM shop.collection(t, who, '', jsonb_build_object('cart_id', rid));
    END IF;
    RETURN shop.cart_get(t, who, rid, '{}'::jsonb);
END;
$$;

CREATE FUNCTION shop.cart_promotion_rows(t text, applied jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    RETURN (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', entry->>'code',
        'application_method', CASE WHEN entry ? 'method_value' THEN jsonb_build_object(
            'value', entry->'method_value', 'type', entry->'method_type',
            'currency_code', entry->'method_currency') END,
        'is_automatic', entry->'is_automatic',
        'is_tax_inclusive', entry->'is_tax_inclusive',
        'id', shop.pricing_rules_external(t, entry->>'promotion_id'))) ORDER BY position), '[]'::jsonb)
    FROM jsonb_array_elements(coalesce(applied->'offers', jsonb_build_array(applied)))
         WITH ORDINALITY AS offers(entry, position)
    WHERE (entry->>'discount')::numeric > 0 AND entry->>'code' <> '');
END;
$$;

-- Checkout without write evidence may explain a stale promotion but cannot
-- redeem it. The committing path rechecks pricing under its policy locks.
CREATE FUNCTION shop.validate_cart_campaigns(t text, held public.cart) RETURNS void
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    expired text;
BEGIN
    SELECT codes.code INTO expired
    FROM jsonb_array_elements_text(held.metadata->'promo_codes') WITH ORDINALITY AS codes(code, position)
    JOIN public.promotion p ON p.code = t || ':' || codes.code AND p.deleted_at IS NULL
        AND p.metadata#>>'{_bloodline,tenant}' = t
    JOIN public.promotion_campaign c ON c.id = p.campaign_id AND starts_with(c.campaign_identifier, t || ':')
    WHERE c.ends_at <= statement_timestamp() OR c.starts_at > statement_timestamp() OR c.deleted_at IS NOT NULL
    ORDER BY codes.position LIMIT 1;
    IF FOUND THEN
        PERFORM shop.api_error(400, 'not_allowed', 'Promotion ' || expired || ' is not active.');
    END IF;
END;
$$;
