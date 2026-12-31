-- The quote is the amount accepted by checkout. An unquoted cart can still
-- show merchandise value, but must not reuse allocations from a prior version.
CREATE FUNCTION shop.checkout_totals(quote jsonb, unquoted numeric) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'subtotal', coalesce((quote->>'subtotal')::numeric, unquoted),
        'discount_total', coalesce((quote->>'discount')::numeric, 0),
        'tax_total', coalesce((quote->>'tax')::numeric, 0),
        'shipping_total', coalesce((quote->>'shipping')::numeric, 0),
        'total', coalesce((quote->>'total')::numeric, unquoted))
$$;

CREATE FUNCTION shop.cart_get(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
    with_collection jsonb;
    held public.cart;
    preview jsonb;
    applied jsonb;
BEGIN
    SELECT * INTO held FROM public.cart c
    WHERE c.id = rid AND shop.cart_access(c, t, who);
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF jsonb_typeof(held.metadata->'quote') = 'object' THEN
        applied := held.metadata->'pricing_applied';
    ELSIF held.region_id IS NOT NULL OR held.metadata->'details' ? 'coupons' OR EXISTS (
        SELECT FROM public.promotion p WHERE p.is_automatic AND p.status = 'active'
          AND p.deleted_at IS NULL AND p.metadata#>>'{_bloodline,tenant}' = t
    ) THEN
        preview := shop.pricing_snapshot(held, shop.cart_preview_details(held), false, true);
        applied := preview->'applied';
    END IF;
    SELECT jsonb_build_object('cart', jsonb_build_object(
        'skipped_promo_codes', '[]'::jsonb,
        'promotions', shop.cart_promotion_rows(t, applied),
        'id', c.id, 'created_at',c.created_at,'updated_at',c.updated_at,'completed_at',c.completed_at,
        'shipping_address_id',c.shipping_address_id,'billing_address_id',c.billing_address_id,
        'region_id', (SELECT coalesce(r.metadata->>'external_id', r.id)
            FROM public.region r WHERE r.id = c.region_id),
        'currency_code', c.currency_code,
        'sales_channel_id', (SELECT coalesce(sc.metadata->>'external_id',sc.id) FROM public.sales_channel sc WHERE sc.id=c.sales_channel_id),
        'email', c.email, 'locale', c.locale,
        'customer_id', c.customer_id,
        'customer', CASE WHEN c.customer_id IS NOT NULL THEN (
            SELECT jsonb_build_object('id', customer.id, 'email', customer.email)
            FROM public.customer customer WHERE customer.id = c.customer_id
              AND customer.metadata->>'tenant' = t AND customer.metadata->>'subject' = who
              AND customer.deleted_at IS NULL AND customer.has_account)
            WHEN c.email IS NOT NULL THEN jsonb_build_object('email', c.email, 'groups','[]'::jsonb) END,
        'metadata', c.metadata->'store_metadata',
        'shipping_address', (SELECT (to_jsonb(a) - ARRAY['customer_id','deleted_at','created_at','updated_at','metadata'])
            || jsonb_build_object('country_code',coalesce(c.metadata->>'initial_country',a.country_code))
            FROM public.cart_address a WHERE a.id = c.shipping_address_id AND a.deleted_at IS NULL),
        'billing_address', (SELECT to_jsonb(a) - ARRAY['customer_id','deleted_at']
            FROM public.cart_address a WHERE a.id = c.billing_address_id AND a.deleted_at IS NULL),
        'version', c.metadata->'version',
        'completed', c.completed_at IS NOT NULL,
        'quote', c.metadata->'quote',
        'item_total', lines.total - coalesce((applied->>'discount')::numeric,0) + coalesce((applied->>'shipping_discount')::numeric,0),
        'shipping_methods', CASE WHEN c.metadata#>>'{quote,delivery}' IS NULL THEN shop.cart_shipping_documents(held,
            lines.total - coalesce((applied->>'discount')::numeric,0) + coalesce((applied->>'shipping_discount')::numeric,0))
            ELSE jsonb_build_array(jsonb_build_object(
                'id', 'casm_' || c.id,
                'shipping_option_id', c.metadata#>>'{quote,delivery}',
                'amount', c.metadata#>'{quote,shipping}',
                -- The provider data object the shopper sent with the selection is kept per profile; a
                -- quoted cart still has to answer with it, because the quote itself does not carry it.
                'data', coalesce((SELECT picked.value->'data'
                    FROM jsonb_each(coalesce(c.metadata->'delivery_choices','{}'::jsonb)) AS picked(key,value)
                    WHERE picked.value->>'option_id' = c.metadata#>>'{quote,delivery}' LIMIT 1
                ), '{}'::jsonb),
                'is_tax_inclusive', coalesce((
                    SELECT pref.is_tax_inclusive FROM public.price_preference pref
                    WHERE pref.attribute = shop.pid(t,'currency_code') AND lower(pref.value) = c.currency_code
                      AND pref.deleted_at IS NULL ORDER BY pref.id LIMIT 1
                ), false),
                'name', coalesce(shop.cart_translation(t, 'shipping_option',
                    c.metadata#>>'{quote,delivery}', c.locale)->>'name',
                    c.metadata#>>'{quote,delivery_name}', c.metadata#>>'{quote,delivery}')
            )) END,
        'items', COALESCE(lines.items, '[]'::jsonb)
    ) || shop.checkout_totals(c.metadata->'quote', lines.total) ||
        CASE WHEN preview IS NULL THEN '{}'::jsonb ELSE jsonb_build_object(
            'discount_total', (applied->>'discount')::numeric,
            'total', lines.total - (applied->>'discount')::numeric) END) INTO result
    FROM (SELECT held.*) c
    CROSS JOIN LATERAL (
        SELECT jsonb_agg(jsonb_build_object(
            'id', l.id,
            'product_id', p.metadata->>'external_id',
            'variant_id', l.variant_id,
            'title', l.title,
            'quantity', l.quantity,
            'unit_price', trim_scale(pricing.unit_price * 100),
            'compare_at_unit_price', CASE WHEN pricing.unit_price < base.amount AND NOT EXISTS (
                SELECT FROM public.price tier WHERE tier.price_set_id=base.price_set_id
                  AND tier.deleted_at IS NULL AND tier.price_list_id IS NULL AND tier.currency_code=c.currency_code
                  AND tier.amount=pricing.unit_price AND coalesce(tier.min_quantity,1)<=l.quantity
                  AND (tier.max_quantity IS NULL OR tier.max_quantity>=l.quantity)
            ) THEN trim_scale(base.amount * 100)
                ELSE trim_scale(l.compare_at_unit_price * 100) END,
            'is_tax_inclusive', CASE WHEN jsonb_typeof(c.metadata->'quote') = 'object'
                THEN l.is_tax_inclusive
                -- Once checkout has supplied details, a line edit invalidates
                -- the quoted flag until the next tax calculation.
                WHEN c.metadata ? 'pricing_line_taxes' THEN false
                ELSE coalesce((
                    SELECT pref.is_tax_inclusive FROM public.price_preference pref
                    WHERE pref.deleted_at IS NULL AND (
                        (pref.attribute = shop.pid(t,'currency_code') AND lower(pref.value) = c.currency_code)
                        OR (pref.attribute = shop.pid(t,'region_id') AND pref.value = c.region_id AND
                            (NOT EXISTS (
                                SELECT FROM public.price p2 WHERE p2.price_set_id = base.price_set_id
                                AND p2.currency_code = c.currency_code AND p2.deleted_at IS NULL
                                AND p2.price_list_id IS NULL AND coalesce(p2.rules_count,0) = 0
                                AND coalesce(p2.min_quantity,1) <= l.quantity AND l.quantity <= p2.max_quantity))))
                    ORDER BY (pref.attribute = shop.pid(t,'region_id')) DESC, pref.id LIMIT 1
                ),false) END,
            'is_discountable', l.is_discountable,
            'metadata', COALESCE(l.metadata, '{}'::jsonb),
            'subtotal', amounts.gross,
            'adjustments', shop.cart_promotion_adjustments(t, l.id, applied, NULL),
            'discount_total', amounts.discount,
            'tax_total', amounts.tax,
            'total', amounts.gross - amounts.discount + amounts.tax
        ) || shop.cart_line_display(held, l, p)
          ORDER BY p.metadata->>'external_id', l.variant_id, l.id) AS items,
        -- A missing base price leaves the cart without a complete subtotal.
        CASE WHEN count(amounts.gross) = count(*) THEN coalesce(sum(amounts.gross), 0)
            END AS total
        FROM public.cart_line_item l
        JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = t
        LEFT JOIN LATERAL (
            SELECT price.amount,price.price_set_id FROM shop.variant_base_price(l.variant_id, c.currency_code) price
            WHERE jsonb_typeof(c.metadata->'quote') IS DISTINCT FROM 'object'
        ) base ON true
        CROSS JOIN LATERAL (
            -- An invalidated quote can leave its member prices on stored lines.
            SELECT CASE WHEN jsonb_typeof(c.metadata->'quote') = 'object' THEN l.unit_price
                ELSE coalesce((preview->'units'->>l.id)::numeric, base.amount)
                END AS unit_price
        ) pricing
        CROSS JOIN LATERAL (
            SELECT trim_scale(pricing.unit_price * l.quantity * 100) AS gross,
                coalesce((applied->'line_discounts'->>l.id)::numeric, 0) AS discount,
                CASE WHEN jsonb_typeof(c.metadata->'quote') = 'object'
                    THEN coalesce((c.metadata->'pricing_line_taxes'->l.id->>'amount')::numeric::bigint, 0)
                    ELSE 0 END AS tax
        ) amounts
        WHERE l.cart_id = c.id AND l.deleted_at IS NULL
    ) lines;
    IF held.region_id IS NOT NULL THEN
        SELECT jsonb_set(result, '{cart,region}', coalesce((
            SELECT jsonb_build_object('id',coalesce(r.metadata->>'external_id',r.id),'currency_code',r.currency_code,
                'name',r.name,'automatic_taxes',r.automatic_taxes,'countries',coalesce((SELECT jsonb_agg(jsonb_build_object('iso_2',country) ORDER BY country)
                    FROM shop.region_countries(r) country),'[]'::jsonb))
                || CASE WHEN '+region.created_at' = ANY(string_to_array(body->>'fields', ','))
                   THEN jsonb_build_object('created_at',r.created_at) ELSE '{}'::jsonb END
            FROM public.region r WHERE r.id = held.region_id AND r.deleted_at IS NULL
        ),'null'::jsonb)) INTO result;
    END IF;
    IF held.region_id IS NOT NULL AND jsonb_typeof(held.metadata->'quote') IS DISTINCT FROM 'object'
       AND jsonb_array_length(result#>'{cart,shipping_methods}')=0 THEN
        result:=jsonb_build_object('cart',shop.cart_merchandise_totals(result->'cart'));
    END IF;
    -- Project only the current version's collection from the same owner.
    SELECT jsonb_set(result, '{cart,payment_collection}', jsonb_build_object(
        'id',pc.id, 'amount',trim_scale(pc.amount * 100), 'currency_code',pc.currency_code))
    INTO with_collection
    FROM public.cart_payment_collection link
    JOIN public.payment_collection pc ON pc.id = link.payment_collection_id
    WHERE link.cart_id = held.id AND link.deleted_at IS NULL AND pc.deleted_at IS NULL
      AND pc.metadata->>'tenant' = t AND pc.metadata->>'subject' = who
      AND pc.metadata->'version' = held.metadata->'version';
    RETURN coalesce(with_collection, result);
END;
$$;

CREATE FUNCTION shop.cart_create(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    cart_id text;
    channel text;
    handle text := nullif(current_setting('shop.store_key',true),'');
    area public.region;
    contact jsonb;
    item jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - ARRAY['sales_channel_id','region_id','promo_codes',
            'email','shipping_address','billing_address','metadata','items','locale','currency_code'] <> '{}'
       OR (body ? 'items' AND jsonb_typeof(body->'items') <> 'array')
       OR (body ? 'metadata' AND (jsonb_typeof(body->'metadata') NOT IN ('object','null')
            OR octet_length((body->'metadata')::text) > 2048))
       OR (body ? 'locale' AND (jsonb_typeof(body->'locale') NOT IN ('string','null')
            OR body->>'locale' COLLATE "C" !~ '^[a-zA-Z]{2,3}(-[a-zA-Z0-9]{2,8}){0,3}$'))
       OR (body ? 'sales_channel_id' AND
           (jsonb_typeof(body->'sales_channel_id') <> 'string' OR body->>'sales_channel_id' = ''))
       OR (body ? 'region_id' AND
           (jsonb_typeof(body->'region_id') <> 'string' OR octet_length(body->>'region_id') NOT BETWEEN 1 AND 255)) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'region_id' THEN
        area := shop.store_region(t, body->>'region_id');
        IF area.id IS NULL THEN PERFORM shop.reject(404); END IF;
    END IF;
    IF body->>'currency_code' IS NOT NULL AND body->>'currency_code' <> coalesce(area.currency_code,'usd') THEN
        RAISE SQLSTATE 'BC443';
    END IF;
    IF handle IS NOT NULL THEN
        SELECT c.id INTO channel FROM public.sales_channel c
        WHERE c.metadata->>'tenant'=t AND c.deleted_at IS NULL AND NOT c.is_disabled
          AND nullif(current_setting('shop.channels',true),'')::jsonb ? c.id
          AND (NOT body ? 'sales_channel_id' OR coalesce(c.metadata->>'external_id',c.id)=body->>'sales_channel_id')
        ORDER BY c.id LIMIT 1;
        IF NOT FOUND THEN PERFORM shop.reject(400); END IF;
    ELSIF body ? 'sales_channel_id' THEN
        PERFORM shop.reject(400);
    END IF;

    cart_id := shop.uid('cart_');
    -- A supplied email never establishes identity. Only the current actor's
    -- own account may participate in group pricing during creation.
    INSERT INTO public.cart (id, region_id, currency_code, sales_channel_id, locale, customer_id, metadata)
    VALUES (cart_id, area.id, coalesce(area.currency_code, 'usd'), channel, body->>'locale',
        (SELECT c.id FROM public.customer c WHERE c.metadata->>'tenant'=t AND c.metadata->>'subject'=who
            AND c.has_account AND c.deleted_at IS NULL AND lower(c.email)=lower(body->>'email')),
        jsonb_build_object('store_key',handle,'initial_country',body#>'{shipping_address,country_code}', 'store_metadata',body->'metadata',
        'tenant', t, 'subject', who, 'version', 1,
        'quote', NULL, 'details', NULL
    ));
    contact := body - ARRAY['sales_channel_id','region_id','promo_codes','metadata','items','locale','currency_code'];
    IF contact->'email' = 'null'::jsonb THEN contact := contact - 'email'; END IF;
    IF contact <> '{}' THEN PERFORM shop.contact(t, who, cart_id, contact); END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(body->'items') LOOP
        IF jsonb_typeof(item) <> 'object' OR NOT item ? 'variant_id' THEN PERFORM shop.reject(400); END IF;
        IF item->'metadata' = 'null'::jsonb THEN item := item - 'metadata'; END IF;
        PERFORM shop.add_line(t, who, cart_id, item);
    END LOOP;
    IF body ? 'promo_codes' THEN
        RETURN shop.cart_change_promotion_codes(t, who, cart_id, 'replace', body->'promo_codes');
    END IF;
    RETURN shop.cart_get(t, who, cart_id, '{}'::jsonb);
END;
$$;
