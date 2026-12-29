CREATE FUNCTION shop.charges(rid text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    snapshot public."order"%ROWTYPE;
    quote jsonb;
    subtotal numeric;
    discount numeric;
    tax numeric;
    shipping numeric;
    shipping_discount numeric;
    line_discounts jsonb;
    line_taxes jsonb;
    line_tax jsonb;
    promotion_code text;
    rate numeric;
    legacy_rate numeric;
    allocated_discount numeric := 0;
    cumulative_discount numeric;
    line_discount numeric;
    line record;
BEGIN
    SELECT * INTO STRICT snapshot FROM public."order" WHERE id = rid;
    quote := snapshot.metadata->'quote';
    subtotal := (quote->>'subtotal')::numeric / 100;
    discount := (quote->>'discount')::numeric / 100;
    tax := (quote->>'tax')::numeric / 100;
    shipping := (quote->>'shipping')::numeric / 100;
    line_discounts := snapshot.metadata->'pricing_line_discounts';
    line_taxes := snapshot.metadata->'pricing_line_taxes';
    shipping_discount := coalesce((snapshot.metadata->>'pricing_shipping_discount')::numeric, 0) / 100;
    promotion_code := coalesce(snapshot.metadata->>'pricing_promotion_code',
        nullif(snapshot.metadata->'details'->>'coupon', ''));

    IF line_taxes IS NULL AND tax > 0 THEN
        legacy_rate := 100 * tax / (subtotal - discount);
    END IF;

    FOR line IN
        SELECT item.id, substr(item.id, length('line_') + 1) AS cart_line_id,
            item.unit_price * snapshot_item.quantity AS gross,
            sum(item.unit_price * snapshot_item.quantity) OVER (ORDER BY item.id) AS cumulative_total
        FROM public.order_item AS snapshot_item
        JOIN public.order_line_item AS item ON item.id = snapshot_item.item_id
        WHERE snapshot_item.order_id = rid AND snapshot_item.version = snapshot.version
          AND snapshot_item.deleted_at IS NULL AND item.deleted_at IS NULL
        ORDER BY item.id
    LOOP
        line_discount := 0;
        IF line_discounts IS NOT NULL THEN
            line_discount := coalesce((line_discounts->>line.cart_line_id)::numeric, 0) / 100;
        ELSIF discount > 0 THEN
            -- Round the cumulative share so the adjustments sum to the quoted discount.
            cumulative_discount := round(discount * line.cumulative_total / subtotal, 2);
            line_discount := cumulative_discount - allocated_discount;
            allocated_discount := cumulative_discount;
        END IF;
        IF line_discount > 0 THEN
            INSERT INTO public.order_line_item_adjustment (id, item_id, code, amount, raw_amount, version)
            VALUES ('adj_' || line.id, line.id, promotion_code,
                    line_discount, shop.raw(line_discount), snapshot.version);
        END IF;
        line_tax := line_taxes->line.cart_line_id;
        -- Apply the effective rate so a consumer can recover the cent-rounded
        -- charge. Retain the configured basis points alongside it.
        rate := coalesce((line_tax->>'amount')::numeric / nullif(line.gross - line_discount, 0), legacy_rate);
        IF rate > 0 THEN
            INSERT INTO public.order_line_item_tax_line (id, item_id, code, rate, raw_rate, data)
            VALUES ('tax_' || line.id, line.id, 'sales', rate, shop.raw(rate), line_tax);
        END IF;
    END LOOP;

    INSERT INTO public.order_shipping_method (id, name, amount, raw_amount)
    VALUES ('ship_' || rid, quote->>'delivery', shipping, shop.raw(shipping));
    INSERT INTO public.order_shipping (id, order_id, version, shipping_method_id)
    VALUES ('os_' || rid, rid, snapshot.version, 'ship_' || rid);
    IF shipping_discount > 0 THEN
        INSERT INTO public.order_shipping_method_adjustment (id, shipping_method_id, code, amount, raw_amount, version)
        VALUES ('adj_ship_' || rid, 'ship_' || rid, promotion_code,
                shipping_discount, shop.raw(shipping_discount), snapshot.version);
    END IF;
END;
$$;
