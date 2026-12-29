CREATE FUNCTION shop.checkout(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    locked_cart public.cart;
    quote jsonb;
    details jsonb;
    version numeric;
    prices jsonb;
    inventory jsonb;
    offer jsonb;
    shipping_id text;
    billing_id text;
BEGIN
    IF jsonb_typeof(body->'version') IS DISTINCT FROM 'number'
       OR body->>'version' !~ '^[1-9][0-9]{0,19}$' THEN
        PERFORM shop.reject(400);
    END IF;
    version := (body->>'version')::numeric;
    locked_cart := shop.owned(t, who, rid);
    PERFORM p.id FROM public.product p
    WHERE p.metadata->>'tenant' = t AND EXISTS (
        SELECT FROM public.cart_line_item line
        WHERE line.cart_id = rid AND line.deleted_at IS NULL AND line.product_id = p.id
    )
    ORDER BY p.id COLLATE "C" FOR SHARE OF p;
    IF EXISTS (SELECT FROM public.cart_line_item line WHERE line.cart_id=rid AND line.deleted_at IS NULL
               AND NOT shop.channel_allows(line.product_id,locked_cart.sales_channel_id)) THEN
        PERFORM shop.reject(409);
    END IF;
    quote := locked_cart.metadata->'quote';
    details := locked_cart.metadata->'details';
    IF locked_cart.metadata->'version' IS DISTINCT FROM to_jsonb(version)
       OR jsonb_typeof(quote) IS DISTINCT FROM 'object'
       OR quote->>'currency' IS DISTINCT FROM locked_cart.currency_code THEN
        PERFORM shop.reject(412);
    END IF;

    -- Repricing locks affected carts before its price row.
    PERFORM price.id FROM public.price price
    WHERE price.deleted_at IS NULL AND EXISTS (
        SELECT FROM public.cart_line_item l
        CROSS JOIN LATERAL shop.variant_base_price(l.variant_id, locked_cart.currency_code) base
        WHERE l.cart_id = rid AND l.deleted_at IS NULL AND price.id = base.id
    )
    ORDER BY price.id FOR SHARE OF price;

    -- Hold policy fixed through repricing and redemption. An unpromoted cart
    -- only needs to keep concurrent edits from changing its selected offer.
    PERFORM shop.pricing_lock_promotions(t, locked_cart.metadata->>'pricing_promotion' IS NOT NULL
        OR coalesce(locked_cart.metadata #> '{pricing_applied,offers}', '[]'::jsonb) <> '[]'::jsonb);
    PERFORM shop.lock_delivery_policy(t, false);
    PERFORM pg_advisory_xact_lock_shared(hashtextextended('pricing:tax:' || t, 0));
    PERFORM pg_advisory_xact_lock_shared(hashtextextended('pricing:preference:' || t, 0));
    BEGIN
        prices := shop.pricing_snapshot(locked_cart, details);
    EXCEPTION WHEN SQLSTATE 'BC400' THEN
        PERFORM shop.reject(412);
    END;
    IF prices->'quote' IS DISTINCT FROM quote
       OR prices->>'promotion_id' IS DISTINCT FROM locked_cart.metadata->>'pricing_promotion'
       OR (locked_cart.metadata ? 'pricing_applied'
           AND prices->'applied' IS DISTINCT FROM locked_cart.metadata->'pricing_applied')
       OR (locked_cart.metadata ? 'pricing_line_taxes'
           AND prices->'line_taxes' IS DISTINCT FROM locked_cart.metadata->'pricing_line_taxes')
       OR EXISTS (
        SELECT FROM public.cart_line_item l WHERE l.cart_id = rid AND l.deleted_at IS NULL
          AND (l.unit_price IS DISTINCT FROM (prices->'units'->>l.id)::numeric
               OR l.is_tax_inclusive IS DISTINCT FROM (prices->>'tax_inclusive')::boolean)
    ) THEN
        PERFORM shop.reject(412);
    END IF;

    PERFORM provider_payment.require_authorized(t, who, rid, version);
    PERFORM shop.place_order_start(t, who, rid);
    FOR offer IN SELECT value FROM jsonb_array_elements(
        coalesce(prices #> '{applied,offers}', jsonb_build_array(prices->'applied')))
    LOOP
        PERFORM shop.pricing_redeem(t, locked_cart.currency_code, offer);
    END LOOP;
    inventory := shop.allocate_cart_stock(t, rid, locked_cart.sales_channel_id);

    -- Use the same destination match as delivery pricing before copying extra address fields.
    -- Keep the admin_address response override reserved for order operations.
    INSERT INTO public.order_address (id, customer_id, company, first_name, last_name,
        address_1, address_2, city, country_code, province, postal_code, phone, metadata)
    SELECT shop.uid('ordaddr_'), locked_cart.customer_id, a.company, a.first_name, a.last_name,
        destination.street, a.address_2, a.city, destination.country,
        coalesce(a.province, destination.province), a.postal_code, a.phone, a.metadata - 'admin_address'
    FROM (VALUES (details->>'country', details->>'address', details->>'province'))
        AS destination(country, street, province)
    LEFT JOIN public.cart_address a ON a.id = locked_cart.shipping_address_id AND a.deleted_at IS NULL
        AND a.country_code = destination.country AND a.address_1 = destination.street
        AND shop.tax_province(a.province) IS NOT DISTINCT FROM destination.province
    WHERE destination.country IS NOT NULL
    RETURNING id INTO shipping_id;

    INSERT INTO public.order_address (id, customer_id, company, first_name, last_name,
        address_1, address_2, city, country_code, province, postal_code, phone, metadata)
    SELECT shop.uid('ordaddr_'), locked_cart.customer_id, a.company, a.first_name, a.last_name,
        a.address_1, a.address_2, a.city, a.country_code, a.province, a.postal_code, a.phone,
        a.metadata - 'admin_address'
    FROM public.cart_address a WHERE a.id = locked_cart.billing_address_id AND a.deleted_at IS NULL
    RETURNING id INTO billing_id;

    INSERT INTO public."order" (id, region_id, customer_id, sales_channel_id, email, currency_code, locale,
        shipping_address_id, billing_address_id, metadata)
    VALUES (rid, locked_cart.region_id, locked_cart.customer_id, locked_cart.sales_channel_id,
            locked_cart.email, locked_cart.currency_code, locked_cart.locale, shipping_id, billing_id,
            locked_cart.metadata || jsonb_build_object('status', 'placed', 'checkout_inventory', inventory));
    INSERT INTO public.order_cart (id, order_id, cart_id)
    VALUES (shop.uid('orcart_'), rid, rid);
    INSERT INTO public.order_payment_collection (id, order_id, payment_collection_id)
    SELECT shop.uid('orpcol_'), rid, collection.id
    FROM public.cart_payment_collection link
    JOIN public.payment_collection collection ON collection.id = link.payment_collection_id
    WHERE link.cart_id = rid AND link.deleted_at IS NULL AND collection.deleted_at IS NULL
      AND collection.metadata @> jsonb_build_object('tenant', t, 'subject', who, 'cart_id', rid, 'version', version)
      AND collection.currency_code = locked_cart.currency_code
      AND collection.amount * 100 = (quote->>'total')::numeric;

    PERFORM shop.order_items(rid);
    UPDATE public.cart
    SET completed_at = now(), updated_at = now(),
        metadata = locked_cart.metadata || jsonb_build_object('version', version + 1)
    WHERE id = rid;
    PERFORM shop.place_order_record(t, rid, 'stock', 'confirmed', rid);
    PERFORM shop.place_order_record(t, rid, 'order', 'confirmed', rid);
    PERFORM shop.event(t, who, rid, 'order.placed');
    RETURN jsonb_build_object('decision', 'applied');
END;
$$;
