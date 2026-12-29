CREATE FUNCTION shop.publish(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    external_id text := body->>'id';
    product_title text := body->>'title';
    product_id text;
    variant_id text;
    inventory_id text;
    price_set_id text;
    amount numeric;
    stock numeric;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['id', 'title', 'unit_price', 'stock'] <> '{}'::jsonb
       OR jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
       OR jsonb_typeof(body->'title') IS DISTINCT FROM 'string'
       OR jsonb_typeof(body->'unit_price') IS DISTINCT FROM 'number'
       OR jsonb_typeof(body->'stock') IS DISTINCT FROM 'number'
       OR external_id COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
       OR product_title !~ '[^[:space:]]' OR octet_length(product_title) > 512
       OR body->>'unit_price' !~ '^[0-9]{1,9}$'
       OR body->>'stock' !~ '^[0-9]{1,7}$' THEN
        PERFORM shop.reject(400);
    END IF;

    amount := trim_scale((body->>'unit_price')::numeric / 100);
    stock := (body->>'stock')::numeric;
    IF amount > 1000000 OR stock > 1000000 THEN
        PERFORM shop.reject(400);
    END IF;

    product_id := shop.pid(t, external_id);
    variant_id := 'variant_' || product_id;
    inventory_id := 'iitem_' || product_id;
    price_set_id := 'pset_' || product_id;

    INSERT INTO public.product (id, handle, title, status, external_id, metadata)
    VALUES (product_id, product_id, product_title, 'published', external_id,
            jsonb_build_object('tenant', t, 'external_id', external_id))
    ON CONFLICT DO NOTHING;
    IF NOT FOUND THEN
        PERFORM shop.reject(409);
    END IF;

    INSERT INTO public.product_variant (id, product_id, title, sku)
    VALUES (variant_id, product_id, product_title, product_id);

    INSERT INTO public.inventory_item (id, sku, title)
    VALUES (inventory_id, product_id, product_title);
    INSERT INTO public.inventory_level (id, inventory_item_id, location_id, stocked_quantity,
                                        raw_stocked_quantity, raw_reserved_quantity, raw_incoming_quantity)
    VALUES ('ilevel_' || product_id, inventory_id, 'loc_' || t, stock,
            shop.raw(stock), shop.raw(0), shop.raw(0));
    INSERT INTO public.product_variant_inventory_item (id, variant_id, inventory_item_id)
    VALUES ('vitem_' || product_id, variant_id, inventory_id);

    INSERT INTO public.price_set (id) VALUES (price_set_id);
    INSERT INTO public.product_variant_price_set (id, variant_id, price_set_id)
    VALUES ('pvps_' || product_id, variant_id, price_set_id);
    INSERT INTO public.price (id, price_set_id, currency_code, amount, raw_amount)
    VALUES ('price_' || product_id, price_set_id, 'usd', amount, shop.raw(amount));

    RETURN shop.product_get(t, who, external_id, '{}'::jsonb);
END;
$$;
