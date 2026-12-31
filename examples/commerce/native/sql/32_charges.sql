CREATE FUNCTION shop.write_order_line_charges(
    item_key text, order_version integer, gross numeric, line_discount numeric,
    line_tax jsonb, offers jsonb, allocation_key text, promotion_code text, legacy_rate numeric DEFAULT NULL
) RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    line_offer record;
    rate numeric;
BEGIN
    IF offers IS NOT NULL THEN
        FOR line_offer IN
            SELECT value AS offer, position, (value->'line_discounts'->>allocation_key)::numeric / 100 AS amount
            FROM jsonb_array_elements(offers) WITH ORDINALITY AS applied(value, position)
            WHERE (value->'line_discounts'->>allocation_key)::numeric > 0
        LOOP
            INSERT INTO public.order_line_item_adjustment
                (id, item_id, promotion_id, code, amount, raw_amount, version)
            VALUES ('adj_' || item_key || '_' || line_offer.position, item_key, line_offer.offer->>'promotion_id',
                line_offer.offer->>'code', line_offer.amount, shop.raw(line_offer.amount), order_version);
        END LOOP;
    ELSIF line_discount > 0 THEN
        INSERT INTO public.order_line_item_adjustment (id, item_id, code, amount, raw_amount, version)
        VALUES ('adj_' || item_key, item_key, promotion_code,
                line_discount, shop.raw(line_discount), order_version);
    END IF;

    -- Apply the effective rate so a consumer can recover the cent-rounded
    -- charge. Retain the configured basis points alongside it.
    rate := coalesce((line_tax->>'amount')::numeric / nullif(gross - line_discount, 0), legacy_rate);
    IF rate > 0 THEN
        INSERT INTO public.order_line_item_tax_line (id, item_id, code, rate, raw_rate, data)
        VALUES ('tax_' || item_key, item_key, 'sales', rate, shop.raw(rate), line_tax);
    END IF;
END;
$$;

CREATE FUNCTION shop.write_order_shipping_discount(
    method_key text, order_version integer, shipping_discount numeric, offers jsonb, promotion_code text
) RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    adjustment_id text := 'adj_' || method_key || CASE WHEN order_version > 1 THEN '_' || order_version ELSE '' END;
BEGIN
    IF shipping_discount <= 0 THEN RETURN; END IF;
    IF offers IS NOT NULL THEN
        -- Medusa allows one adjustment per shipping method version. The quote
        -- and order snapshot retain the individual offers behind its amount.
        INSERT INTO public.order_shipping_method_adjustment
            (id, shipping_method_id, promotion_id, code, description, amount, raw_amount, version)
        SELECT adjustment_id, method_key,
            CASE WHEN count(*) = 1 THEN max(value->>'promotion_id') END,
            CASE WHEN count(*) = 1 THEN max(value->>'code') END,
            CASE WHEN count(*) > 1 THEN string_agg(value->>'code', ', ' ORDER BY position) END,
            shipping_discount, shop.raw(shipping_discount), order_version
        FROM jsonb_array_elements(offers) WITH ORDINALITY AS applied(value, position)
        WHERE (value->>'shipping_discount')::numeric > 0;
    ELSE
        INSERT INTO public.order_shipping_method_adjustment (id, shipping_method_id, code, amount, raw_amount, version)
        VALUES (adjustment_id, method_key, promotion_code,
                shipping_discount, shop.raw(shipping_discount), order_version);
    END IF;
END;
$$;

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
    promotion_code text;
    offers jsonb;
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
    offers := snapshot.metadata #> '{pricing_applied,offers}';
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
        PERFORM shop.write_order_line_charges(line.id, snapshot.version, line.gross, line_discount,
            line_taxes->line.cart_line_id, offers, line.cart_line_id, promotion_code, legacy_rate);
    END LOOP;

    -- A merchandise-only collection has no delivery selection to snapshot.
    IF quote->>'delivery' IS NULL AND shipping = 0 AND shipping_discount = 0 THEN RETURN; END IF;
    INSERT INTO public.order_shipping_method (id, name, amount, raw_amount, shipping_option_id)
    VALUES ('ship_' || rid, coalesce(quote->>'delivery_name', quote->>'delivery'), shipping, shop.raw(shipping),
        CASE WHEN quote ? 'delivery_name' THEN shop.pid(snapshot.metadata->>'tenant', quote->>'delivery') END);
    INSERT INTO public.order_shipping (id, order_id, version, shipping_method_id)
    VALUES ('os_' || rid, rid, snapshot.version, 'ship_' || rid);
    PERFORM shop.write_order_shipping_discount('ship_' || rid, snapshot.version,
        shipping_discount, offers, promotion_code);
END;
$$;
