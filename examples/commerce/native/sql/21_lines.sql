CREATE FUNCTION shop.check_line_stock(t text, cart_key text, variant_key text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF EXISTS (
        WITH demand AS MATERIALIZED (
            SELECT * FROM shop.cart_stock(t, cart_key)
        ), locations AS (
            SELECT site.location_id
            FROM public.cart c
            CROSS JOIN LATERAL shop.stock_locations(t,
                CASE WHEN c.sales_channel_id IS NOT NULL THEN ARRAY[c.sales_channel_id] END
            ) site
            WHERE c.id = cart_key AND c.metadata->>'tenant' = t
        ), available AS (
            SELECT l.item_id, sum(l.available) AS quantity
            FROM shop.stock_levels(ARRAY(SELECT location_id FROM locations)) l
            WHERE EXISTS (SELECT FROM demand d WHERE d.item_id = l.item_id)
            GROUP BY l.item_id
        )
        SELECT FROM demand d
        WHERE d.variant_id = variant_key AND NOT d.allow_backorder
          AND (d.item_id IS NULL OR d.required <= 0)
        UNION ALL
        SELECT FROM demand d LEFT JOIN available l USING (item_id)
        WHERE NOT d.allow_backorder AND EXISTS (
            SELECT FROM demand changed WHERE changed.variant_id = variant_key
              AND changed.item_id = d.item_id
        )
        GROUP BY d.item_id, l.quantity
        HAVING sum(d.required) > coalesce(l.quantity, 0)
    ) THEN
        RAISE SQLSTATE 'BC424';
    END IF;
END;
$$;

CREATE FUNCTION shop.line_changed(t text, who text, rid text) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    PERFORM provider_payment.protect_authorization_quote(t, ARRAY[rid]);
    UPDATE public.cart
    SET metadata = metadata || jsonb_build_object('version', (metadata->>'version')::bigint + 1,
                                                  'quote', NULL),
        updated_at = statement_timestamp()
    WHERE id = rid AND deleted_at IS NULL AND completed_at IS NULL
      AND metadata->>'tenant' = t AND metadata->>'subject' = who;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN shop.cart_get(t, who, rid, '{}');
END;
$$;

CREATE FUNCTION shop.add_line(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    product_key text := body->>'product_id';
    variant_key text := body->>'variant_id';
    extra jsonb := COALESCE(body->'metadata', '{}');
    held public.cart;
    product text;
    product_label text;
    discountable boolean;
    label text;
    sku text;
    barcode text;
    selected_options jsonb;
    amount numeric;
    line public.cart_line_item;
    managed boolean;
    units integer;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF (jsonb_typeof(body->'quantity') = 'number'
        AND (body->>'quantity' ~ '^[0-9]{1,2}$' OR (variant_key IS NOT NULL AND body->>'quantity' ~ '^[1-9][0-9]{2}$'))
        AND ((jsonb_typeof(body->'product_id') = 'string' AND product_key <> ''
              AND body - ARRAY['product_id','quantity'] = '{}')
          OR (jsonb_typeof(body->'variant_id') = 'string' AND variant_key <> ''
              AND body - ARRAY['variant_id','quantity','metadata'] = '{}'
              AND jsonb_typeof(extra) = 'object' AND octet_length(extra::text) <= 1024
              AND body->>'quantity' <> '0'))) IS NOT TRUE THEN
        PERFORM shop.reject(400);
    END IF;
    held := shop.owned(t, who, rid);
    units := (body->>'quantity')::integer;
    IF units = 0 THEN
        DELETE FROM public.cart_line_item l
        WHERE l.cart_id = rid AND l.product_id = shop.pid(t, product_key)
          AND l.variant_id = 'variant_' || l.product_id
          AND l.metadata = '{}' AND l.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        RETURN shop.line_changed(t, who, rid);
    END IF;

    variant_key := coalesce(variant_key, 'variant_' || shop.pid(t, product_key));
    -- Catalog changes to a variant and its stock links hold the parent lock.
    SELECT p.id, p.title, p.discountable INTO product, product_label, discountable
    FROM public.product p
    WHERE p.metadata->>'tenant' = t AND p.status = 'published' AND p.deleted_at IS NULL
      AND shop.channel_allows(p.id, held.sales_channel_id) AND EXISTS (
          SELECT FROM public.product_variant v WHERE v.id = variant_key AND v.product_id = p.id
      )
    FOR SHARE OF p;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT v.title, coalesce(v.metadata->>'sku', v.sku), v.barcode, v.metadata->'options', price.amount, v.manage_inventory
    INTO label, sku, barcode, selected_options, amount, managed
    FROM public.product_variant v
    LEFT JOIN LATERAL shop.variant_base_price(v.id, held.currency_code) price ON true
    WHERE v.id = variant_key AND v.product_id = product AND v.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    -- The legacy product shortcut resolves only sellable products in this currency.
    IF amount IS NULL AND product_key IS NOT NULL THEN PERFORM shop.reject(404); END IF;
    IF amount IS NULL THEN RAISE SQLSTATE 'BC445' USING MESSAGE=variant_key; END IF;
    IF units > 99 AND managed IS NOT FALSE THEN PERFORM shop.reject(400); END IF;
    SELECT l.* INTO line FROM public.cart_line_item l
    WHERE l.cart_id = rid AND l.variant_id = variant_key
      AND l.metadata = extra AND l.deleted_at IS NULL;
    IF FOUND THEN
        IF product_key IS NULL THEN units := units + line.quantity; END IF;
        IF units > (CASE WHEN managed IS FALSE AND product_key IS NULL THEN 999 ELSE 99 END) THEN PERFORM shop.reject(409); END IF;
        UPDATE public.cart_line_item
        SET quantity = units, unit_price = amount, raw_unit_price = shop.raw(amount),
            updated_at = statement_timestamp()
        WHERE id = line.id;
    ELSE
        INSERT INTO public.cart_line_item (
            id, cart_id, title, product_id, product_title, variant_id, variant_title,
            variant_sku, variant_barcode, variant_option_values, quantity, unit_price, raw_unit_price, metadata, is_discountable
        ) VALUES (
            shop.uid('cali_'), rid, label, product, product_label, variant_key, label,
            sku, barcode, nullif(selected_options, 'null'), units, amount, shop.raw(amount), extra, discountable
        );
    END IF;
    PERFORM shop.check_line_stock(t, rid, variant_key);
    RETURN shop.line_changed(t, who, rid);
END;
$$;

CREATE FUNCTION shop.edit_line(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    line_key text := body->>'line_id';
    held public.cart;
    variant_key text;
    units integer;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF (body - ARRAY['line_id','quantity'] = '{}'
        AND jsonb_typeof(body->'line_id') = 'string' AND line_key <> ''
        AND jsonb_typeof(body->'quantity') = 'number'
        AND body->>'quantity' ~ '^[0-9]{1,2}$') IS NOT TRUE THEN
        PERFORM shop.reject(400);
    END IF;
    units := (body->>'quantity')::integer;
    IF units = 0 THEN
        RETURN shop.delete_line(t, who, rid, jsonb_build_object('line_id', line_key));
    END IF;

    held := shop.owned(t, who, rid);
    PERFORM FROM public.cart_line_item l
    JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = t
        AND p.status = 'published' AND p.deleted_at IS NULL
    WHERE l.cart_id = rid AND l.id = line_key AND l.deleted_at IS NULL
      AND shop.channel_allows(p.id, held.sales_channel_id)
    FOR SHARE OF p;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    UPDATE public.cart_line_item l
    SET quantity = units, unit_price = price.amount, raw_unit_price = shop.raw(price.amount),
        updated_at = statement_timestamp()
    FROM public.product_variant v
    CROSS JOIN LATERAL shop.variant_base_price(v.id, held.currency_code) price
    WHERE l.cart_id = rid AND l.id = line_key AND l.deleted_at IS NULL
      AND v.id = l.variant_id AND v.product_id = l.product_id AND v.deleted_at IS NULL
    RETURNING l.variant_id INTO variant_key;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    PERFORM shop.check_line_stock(t, rid, variant_key);
    RETURN shop.line_changed(t, who, rid);
END;
$$;

CREATE FUNCTION shop.delete_line(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF (body - 'line_id' = '{}'
        AND jsonb_typeof(body->'line_id') = 'string' AND body->>'line_id' <> '') IS NOT TRUE THEN
        PERFORM shop.reject(400);
    END IF;
    PERFORM shop.owned(t, who, rid);
    DELETE FROM public.cart_line_item l
    WHERE l.cart_id = rid AND l.id = body->>'line_id' AND l.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN shop.line_changed(t, who, rid);
END;
$$;
