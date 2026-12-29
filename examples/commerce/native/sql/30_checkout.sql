CREATE FUNCTION shop.checkout(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    locked_cart public.cart;
    quote jsonb;
    version numeric;
    prices jsonb;
    demand record;
    stock public.inventory_level;
    consumed numeric;
    inventory jsonb := '[]';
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

    -- Reject a retired coupon or a changed tax, tier or list price before stock moves.
    IF locked_cart.metadata->>'pricing_promotion' IS NOT NULL THEN
        PERFORM shop.pricing_lock_promotions(t);
    END IF;
    BEGIN
        prices := shop.pricing_snapshot(locked_cart, locked_cart.metadata->'details');
    EXCEPTION WHEN SQLSTATE 'BC400' THEN
        PERFORM shop.reject(412);
    END;
    IF prices->'quote' IS DISTINCT FROM quote
       OR prices->>'promotion_id' IS DISTINCT FROM locked_cart.metadata->>'pricing_promotion'
       OR EXISTS (
        SELECT FROM public.cart_line_item l WHERE l.cart_id = rid AND l.deleted_at IS NULL
          AND l.unit_price IS DISTINCT FROM (prices->'units'->>l.id)::numeric
    ) THEN
        PERFORM shop.reject(412);
    END IF;

    PERFORM shop.pricing_redeem(t, locked_cart.currency_code, prices->>'promotion_id', (quote->>'discount')::numeric);

    -- Lock stock levels in the same order across carts. For a shared level,
    -- satisfy strict demand before allocating any remaining stock to backorders.
    FOR demand IN
        SELECT * FROM shop.cart_stock(t, rid) d
        ORDER BY d.level_id COLLATE "C", d.allow_backorder, d.line_id COLLATE "C"
    LOOP
        IF demand.required <= 0 THEN PERFORM shop.reject(409); END IF;
        SELECT level.* INTO stock
        FROM public.inventory_level level
        WHERE level.id = demand.level_id AND level.inventory_item_id = demand.item_id
          AND level.location_id = 'loc_' || t AND level.deleted_at IS NULL
        FOR UPDATE OF level;

        IF NOT FOUND THEN
            IF NOT demand.allow_backorder THEN PERFORM shop.reject(409); END IF;
            consumed := 0;
        ELSE
            consumed := least(demand.required, greatest(stock.stocked_quantity - stock.reserved_quantity, 0));
            IF consumed < demand.required AND NOT demand.allow_backorder THEN
                PERFORM shop.reject(409);
            END IF;
            IF consumed > 0 THEN
                UPDATE public.inventory_level level
                SET stocked_quantity = stock.stocked_quantity - consumed,
                    raw_stocked_quantity = shop.raw(stock.stocked_quantity - consumed),
                    updated_at = now()
                WHERE level.id = stock.id;
            END IF;
        END IF;

        IF demand.item_id IS NOT NULL THEN
            inventory := inventory || jsonb_build_array(jsonb_build_object(
                'line_id', 'line_' || demand.line_id, 'item_id', demand.item_id,
                'level_id', demand.level_id, 'required', demand.required, 'consumed', consumed));
        END IF;
    END LOOP;

    INSERT INTO public."order" (id, region_id, customer_id, sales_channel_id, email, currency_code, locale, metadata)
    VALUES (rid, locked_cart.region_id, locked_cart.customer_id, locked_cart.sales_channel_id,
            locked_cart.email, locked_cart.currency_code, locked_cart.locale,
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
    PERFORM shop.event(t, who, rid, 'order.placed');
    RETURN jsonb_build_object('decision', 'applied');
END;
$$;
