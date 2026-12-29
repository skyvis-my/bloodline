CREATE FUNCTION shop.restock(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    product_id text := shop.pid(t, rid);
    quantity bigint;
    current_stock numeric;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - 'quantity' <> '{}' OR jsonb_typeof(body->'quantity') IS DISTINCT FROM 'number'
       OR body->>'quantity' !~ '^[0-9]{1,10}$' THEN
        PERFORM shop.reject(400);
    END IF;
    quantity := (body->>'quantity')::bigint;
    IF quantity NOT BETWEEN 1 AND 1000000000 THEN PERFORM shop.reject(400); END IF;

    SELECT level.stocked_quantity INTO current_stock
    FROM public.inventory_level level
    JOIN public.product p ON p.id = product_id
    WHERE level.id = 'ilevel_' || product_id AND level.deleted_at IS NULL
      AND p.deleted_at IS NULL AND p.metadata->>'tenant' = t AND p.metadata->>'external_id' = rid
    FOR UPDATE OF level;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF current_stock > 9223372036854775807 - quantity THEN PERFORM shop.reject(409); END IF;

    UPDATE public.inventory_level
    SET stocked_quantity = current_stock + quantity,
        raw_stocked_quantity = shop.raw(current_stock + quantity), updated_at = now()
    WHERE id = 'ilevel_' || product_id;
    PERFORM shop.event(t,who,rid,'inventory.restocked');
    RETURN shop.product_get(t, who, rid, '{}');
END;
$$;

CREATE FUNCTION shop.reprice(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    internal_id text := shop.pid(t, rid);
    dollars numeric;
    current_price numeric;
    cart_ids text[];
    quoted_cart_ids text[];
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - 'unit_price' <> '{}' OR jsonb_typeof(body->'unit_price') IS DISTINCT FROM 'number'
       OR body->>'unit_price' !~ '^[0-9]{1,9}$' THEN
        PERFORM shop.reject(400);
    END IF;
    dollars := trim_scale((body->>'unit_price')::numeric / 100);

    IF NOT EXISTS (SELECT FROM public.product p WHERE p.id = internal_id
                   AND p.deleted_at IS NULL AND p.metadata->>'tenant' = t
                   AND p.metadata->>'external_id' = rid) THEN
        PERFORM shop.reject(404);
    END IF;

    -- Take cart locks in the same order as checkout before locking the price.
    cart_ids := ARRAY(
        SELECT c.id FROM public.cart c
        WHERE c.metadata->>'tenant' = t AND c.completed_at IS NULL AND c.deleted_at IS NULL
          AND EXISTS (SELECT FROM public.cart_line_item l WHERE l.cart_id = c.id
                      AND l.product_id = internal_id AND l.deleted_at IS NULL)
        ORDER BY c.id FOR UPDATE OF c
    );

    SELECT p.amount INTO current_price FROM public.price p
    WHERE p.id = 'price_' || internal_id AND p.deleted_at IS NULL AND p.currency_code = 'usd'
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF dollars <> current_price THEN
        quoted_cart_ids := ARRAY(SELECT c.id FROM public.cart c WHERE c.id = ANY(cart_ids)
            AND c.metadata->'quote' <> 'null'::jsonb);
        PERFORM provider_payment.protect_authorization_quote(t, quoted_cart_ids);
        UPDATE public.price SET amount = dollars, raw_amount = shop.raw(dollars), updated_at = now()
        WHERE id = 'price_' || internal_id;
        UPDATE public.cart c
        SET metadata = c.metadata || jsonb_build_object('quote', NULL, 'version', (c.metadata->>'version')::bigint + 1),
            updated_at = now()
        WHERE c.id = ANY(quoted_cart_ids);
    END IF;

    RETURN shop.product_get(t, who, rid, '{}');
END;
$$;
