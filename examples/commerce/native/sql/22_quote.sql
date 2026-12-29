CREATE FUNCTION shop.quote(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    guest_email text := body->>'email';
    guest_address text := body->>'address';
    prices jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    IF body - ARRAY['email', 'country', 'address', 'coupon'] <> '{}'::jsonb
        OR jsonb_typeof(body->'email') IS DISTINCT FROM 'string'
        OR jsonb_typeof(body->'country') IS DISTINCT FROM 'string'
        OR jsonb_typeof(body->'address') IS DISTINCT FROM 'string'
        OR jsonb_typeof(body->'coupon') IS DISTINCT FROM 'string'
        OR octet_length(guest_email) > 254
        OR guest_email !~ '^[^@ ]+@[^@ ]*[.][^@ ]*$'
        OR (body->>'country') COLLATE "C" !~ '^[a-z]{2}$'
        OR octet_length(guest_address) > 512
        OR guest_address !~ '[^[:space:]]'
        OR octet_length(body->>'coupon') > 255 THEN
        PERFORM shop.reject(400);
    END IF;

    prices := shop.pricing_snapshot(shop.owned(t, who, rid), body);
    UPDATE public.cart_line_item AS line
    SET unit_price = (prices->'units'->>line.id)::numeric,
        raw_unit_price = shop.raw((prices->'units'->>line.id)::numeric),
        updated_at = now()
    WHERE line.cart_id = rid AND line.deleted_at IS NULL;

    UPDATE public.cart AS cart
    SET email = guest_email, updated_at = now(),
        metadata = cart.metadata || jsonb_build_object(
            'version', (cart.metadata->>'version')::bigint + 1,
            'details', body,
            'pricing_promotion', prices->'promotion_id',
            'quote', prices->'quote'
        )
    WHERE cart.id = rid;

    RETURN shop.cart_get(t, who, rid, '{}'::jsonb);
END;
$$;
