-- A STABLE calculation keeps all policy reads on the same statement snapshot.
-- Quote and checkout both hold the cart lock before asking for this calculation.
CREATE FUNCTION shop.pricing_snapshot(held public.cart, details jsonb, shipping_preview boolean DEFAULT false,
    merchandise_preview boolean DEFAULT false, preview_method jsonb DEFAULT NULL,
    taxes_only boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    t text := held.metadata->>'tenant';
    destination text := details->>'country';
    area text;
    customer_aliases jsonb;
    customer_email text;
    region_aliases jsonb;
    channel_aliases jsonb;
    audiences jsonb;
    units jsonb;
    lines jsonb;
    coupon jsonb;
    codes jsonb;
    facts jsonb;
    identity jsonb;
    delivery jsonb;
    public_offers jsonb;
    quote jsonb;
    line_discounts jsonb;
    shipping_discount numeric;
    subtotal numeric;
    discount numeric;
    net numeric;
    tax numeric;
    taxes jsonb;
    shipping numeric;
    total numeric;
    -- Delivered to shop.delivery_option, which owns the tax-only fallback.
    unselected boolean := taxes_only AND details->>'option_id' IS NULL;
BEGIN
    -- Before an address exists, use the cart's selected region for price rules.
    -- Checkout still validates the destination against the region.
    area := CASE WHEN merchandise_preview AND destination IS NULL THEN held.region_id
        ELSE shop.cart_pricing_region(held, destination) END;
    SELECT jsonb_build_array(r.id, r.metadata->>'external_id') INTO region_aliases
    FROM public.region r WHERE r.id = area AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL;
    region_aliases := coalesce(region_aliases, CASE WHEN area IS NOT NULL THEN jsonb_build_array(area) END);

    SELECT jsonb_build_array(c.id, c.metadata->>'subject', shop.pricing_rules_external(t, c.id)), c.email
    INTO customer_aliases, customer_email
    FROM public.customer c
    WHERE c.id = held.customer_id AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t;
    SELECT jsonb_build_array(c.id, c.metadata->>'external_id', shop.pricing_rules_external(t, c.id))
    INTO channel_aliases
    FROM public.sales_channel c
    WHERE c.id = held.sales_channel_id AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t;
    SELECT coalesce(jsonb_agg(DISTINCT member.id), '[]'::jsonb) INTO audiences
    FROM shop.pricing_groups(t, held.customer_id) g
    CROSS JOIN LATERAL (VALUES (g.id), (g.external_id), (shop.pricing_rules_external(t, g.id))) member(id)
    WHERE member.id IS NOT NULL;

    WITH preference AS (
        SELECT pref.is_tax_inclusive FROM public.price_preference pref
        WHERE pref.deleted_at IS NULL AND (
            (pref.attribute = shop.pid(t,'currency_code') AND lower(pref.value) = held.currency_code)
            OR (pref.attribute = shop.pid(t,'region_id') AND region_aliases ? pref.value))
        ORDER BY (pref.attribute = shop.pid(t,'region_id')) DESC, pref.id LIMIT 1
    ), priced AS MATERIALIZED (
        SELECT l.id, l.quantity, l.is_discountable,
            CASE WHEN destination IS NOT NULL AND (SELECT is_tax_inclusive FROM preference)
                THEN (SELECT rate FROM shop.pricing_tax_line_rate(t, destination, details->>'province', p.id))
            END AS included_rate, shop.pricing_item_facts(t, p) AS facts,
            shop.pricing_unit(t, base.price_set_id, base.amount, held.currency_code,
                l.quantity, area, audiences) AS amount
        FROM public.cart_line_item l
        JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = t
            AND p.status = 'published' AND p.deleted_at IS NULL
        JOIN public.product_variant v ON v.id = l.variant_id AND v.product_id = p.id AND v.deleted_at IS NULL
        CROSS JOIN LATERAL shop.variant_base_price(v.id, held.currency_code) base
        WHERE l.cart_id = held.id AND l.deleted_at IS NULL AND l.quantity > 0
    )
    SELECT jsonb_object_agg(id, amount), trim_scale(sum(quantity * amount * 100)),
        jsonb_agg(jsonb_build_object('id', id, 'quantity', quantity, 'amount', trim_scale(amount * 100),
            'discountable', is_discountable, 'included_rate', coalesce(included_rate,0), 'facts', priced.facts))
    INTO units, subtotal, lines FROM priced
    HAVING count(amount) = (
        SELECT count(*) FROM public.cart_line_item WHERE cart_id = held.id AND deleted_at IS NULL
    );
    IF subtotal IS NULL AND merchandise_preview THEN RETURN NULL; END IF;
    IF subtotal IS NULL THEN PERFORM shop.reject(400); END IF;
    IF shipping_preview THEN RETURN jsonb_build_object('subtotal', subtotal); END IF;

    codes := shop.pricing_coupon_codes(details);
    facts := jsonb_strip_nulls(jsonb_build_object(
        'subtotal', subtotal, 'customer', customer_aliases,
        -- Guest customer conditions never confer an account, group or owner.
        'guest_customer', CASE WHEN held.customer_id IS NULL AND held.email IS NOT NULL THEN (
            SELECT jsonb_agg(c.id) FROM public.customer c
            WHERE c.metadata->>'tenant'=t AND NOT c.has_account AND c.deleted_at IS NULL
              AND lower(c.email)=lower(held.email)
        ) END,
        'customer_group', CASE WHEN customer_aliases IS NOT NULL THEN audiences END,
        'region', region_aliases, 'sales_channel', channel_aliases,
        'country', jsonb_build_array(destination),
        'currency_code', jsonb_build_array(held.currency_code)
    ));
    identity := jsonb_build_object('customer_id', customer_aliases->>0,
        'email', lower(btrim(coalesce(customer_email, details->>'email'))));
    IF preview_method IS NOT NULL THEN
        SELECT offer.applied INTO coupon
        FROM public.promotion p
        JOIN public.promotion_application_method m ON m.promotion_id = p.id
            AND m.deleted_at IS NULL AND m.target_type = 'shipping_methods'
        CROSS JOIN LATERAL (
            SELECT shop.pricing_offer(t, p, held.currency_code, facts, identity, lines, subtotal,
                preview_method->>'id', (preview_method->>'amount')::numeric) AS applied OFFSET 0
        ) offer
        WHERE p.status = 'active' AND p.deleted_at IS NULL AND p.metadata #>> '{_bloodline,tenant}' = t
            AND (p.is_automatic OR codes ? (p.metadata #>> '{_bloodline,code}'))
            AND (offer.applied->>'shipping_discount')::numeric > 0
        ORDER BY (offer.applied->>'shipping_discount')::numeric DESC, p.code COLLATE "C" LIMIT 1;
        RETURN coupon;
    END IF;
    IF merchandise_preview THEN
        coupon := shop.pricing_stack(held, details, area, codes, facts, identity, lines, subtotal, true);
        RETURN jsonb_build_object('units', units, 'applied', coupon);
    END IF;
    IF codes IS NULL THEN
        delivery := shop.delivery_option(held, details, subtotal, subtotal, area, unselected);
        coupon := shop.pricing_coupon(t, details->>'coupon', subtotal, held.currency_code,
            facts, identity, lines, CASE WHEN delivery ? 'name' THEN delivery->>'id' END,
            (delivery->>'amount')::numeric);
    ELSE
        coupon := shop.pricing_stack(held, details, area, codes, facts, identity, lines, subtotal);
        SELECT coalesce(jsonb_agg(jsonb_build_object('code', offer->>'code',
            'discount', trim_scale((offer->>'discount')::numeric), 'shipping_discount', (offer->>'shipping_discount')::bigint)
            ORDER BY position), '[]'::jsonb)
        INTO public_offers FROM jsonb_array_elements(coupon->'offers') WITH ORDINALITY AS applied(offer, position);
    END IF;
    discount := (coupon->>'discount')::numeric;
    line_discounts := coupon->'line_discounts';
    shipping_discount := (coupon->>'shipping_discount')::numeric;
    net := subtotal - (discount - shipping_discount);
    taxes := shop.pricing_tax(held, destination, details->>'province', area, units, subtotal, net, line_discounts);
    tax := (taxes->>'total')::numeric;
    delivery := shop.delivery_option(held, details, subtotal, net, area, unselected);
    shipping := (delivery->>'amount')::numeric;
    total := net + tax + shipping - shipping_discount;
    -- Keep fractional catalog prices through allocation. Settlement must be
    -- representable in the payment provider's integer minor units.
    IF total <> trunc(total) THEN PERFORM shop.reject(400); END IF;
    IF total IS NULL OR net NOT BETWEEN 0 AND subtotal OR shipping_discount NOT BETWEEN 0 AND shipping
       OR tax < 0 OR greatest(subtotal, total) > 9223372036854775807 THEN
        PERFORM shop.reject(400);
    END IF;
    quote := jsonb_build_object('subtotal', trim_scale(subtotal), 'discount', trim_scale(discount), 'tax', tax::bigint,
        'shipping', shipping::bigint, 'total', total::bigint, 'currency', held.currency_code,
        'delivery', delivery->>'id');
    IF delivery ? 'name' THEN
        quote := quote || jsonb_build_object('delivery_name', delivery->>'name');
    END IF;
    IF codes IS NOT NULL THEN
        quote := quote || jsonb_build_object('promotions', public_offers);
    END IF;
    RETURN jsonb_build_object('units', units, 'promotion_id', coupon->>'promotion_id',
        'applied', coupon, 'line_taxes', taxes->'lines', 'tax_inclusive', taxes->'inclusive', 'quote', quote);
END;
$$;
