CREATE FUNCTION shop.recalculate_delivery(t text, who text, rid text, coupon text) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    cart public.cart := shop.owned(t, who, rid);
    details jsonb := cart.metadata->'details';
BEGIN
    IF jsonb_typeof(details) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(404);
    END IF;
    IF coupon IS NOT NULL THEN
        details := details || jsonb_build_object('coupon', coupon);
    END IF;
    RETURN shop.quote(t, who, rid, details);
END;
$$;

CREATE FUNCTION shop.delivery_select(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF body->>'option_id' IS DISTINCT FROM 'ground' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN shop.recalculate_delivery(t, who, rid, NULL);
END;
$$;

CREATE FUNCTION shop.delivery_taxes(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.recalculate_delivery(t, who, rid, NULL);
END;
$$;

CREATE FUNCTION shop.delivery_add(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body->'code') IS DISTINCT FROM 'string' OR body->>'code' = '' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN shop.recalculate_delivery(t, who, rid, body->>'code');
END;
$$;

CREATE FUNCTION shop.delivery_clear(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.recalculate_delivery(t, who, rid, '');
END;
$$;

CREATE FUNCTION shop.options_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN '{"shipping_options":[{"id":"ground","amount":300,"country_code":"us"}]}'::jsonb;
END;
$$;

CREATE FUNCTION shop.calculate(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    cart_id text := body->>'cart_id';
    shipping jsonb;
BEGIN
    IF rid IS DISTINCT FROM 'ground' THEN
        PERFORM shop.reject(404);
    END IF;
    IF jsonb_typeof(body->'cart_id') IS DISTINCT FROM 'string' OR cart_id = '' THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT c.metadata->'quote'->'shipping' INTO shipping
    FROM public.cart c
    WHERE c.id = cart_id AND c.deleted_at IS NULL
      AND c.metadata->>'tenant' = t AND c.metadata->>'subject' = who
      AND c.metadata->'quote'->>'delivery' = rid;
    IF NOT FOUND OR jsonb_typeof(shipping) IS DISTINCT FROM 'number' THEN
        PERFORM shop.reject(404);
    END IF;

    RETURN jsonb_build_object('shipping_option', jsonb_build_object('id', rid, 'amount', shipping));
END;
$$;
