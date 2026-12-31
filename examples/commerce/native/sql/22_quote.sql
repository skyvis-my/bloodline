CREATE FUNCTION shop.quote(t text, who text, rid text, body jsonb, taxes_only boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    guest_email text := body->>'email';
    guest_address text := body->>'address';
    prices jsonb;
    held public.cart;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    IF body - ARRAY['email', 'country', 'province', 'address', 'coupon', 'coupons', 'option_id'] <> '{}'::jsonb
        OR ((body ? 'email' OR (NOT taxes_only AND NOT body ? 'option_id'))
            AND jsonb_typeof(body->'email') IS DISTINCT FROM 'string')
        OR jsonb_typeof(body->'country') IS DISTINCT FROM 'string'
        OR jsonb_typeof(body->'address') IS DISTINCT FROM 'string'
        OR (body ? 'province' AND jsonb_typeof(body->'province') <> 'string')
        OR (body ? 'option_id' AND (jsonb_typeof(body->'option_id') <> 'string'
            OR octet_length(body->>'option_id') NOT BETWEEN 1 AND 255))
        OR octet_length(guest_email) > 254
        OR guest_email !~ '^[^@ ]+@[^@ ]*[.][^@ ]*$'
        OR (body->>'country') COLLATE "C" !~ '^[a-z]{2}$'
        OR octet_length(guest_address) > 512
        OR guest_address !~ '[^[:space:]]' THEN
        PERFORM shop.reject(400);
    END IF;

    held := shop.owned(t, who, rid);
    -- A shipping method may be selected before the guest supplies an email, and a tax
    -- recalculation carries the destination the cart already holds rather than a contact.
    IF guest_email IS NULL AND held.email IS NOT NULL AND NOT taxes_only
        THEN PERFORM shop.reject(400); END IF;
    PERFORM provider_payment.protect_authorization_quote(t, ARRAY[rid]);
    IF NOT body ? 'option_id' AND held.metadata->'details' ? 'option_id' THEN
        body := body || jsonb_build_object('option_id', held.metadata->'details'->'option_id');
    END IF;
    IF NOT body ?| ARRAY['coupon','coupons'] AND held.metadata->'details' ? 'coupons' THEN
        body := body || jsonb_build_object('coupons', held.metadata#>'{details,coupons}');
    END IF;
    body := shop.quote_destination(held, body);
    prices := shop.pricing_snapshot(held, body, false, false, NULL, taxes_only);
    IF prices->'quote' ? 'delivery_name' THEN
        body := body || jsonb_build_object('option_id', prices->'quote'->'delivery');
    END IF;
    UPDATE public.cart_line_item AS line
    SET unit_price = (prices->'units'->>line.id)::numeric,
        raw_unit_price = shop.raw((prices->'units'->>line.id)::numeric),
        is_tax_inclusive = (prices->>'tax_inclusive')::boolean,
        updated_at = now()
    WHERE line.cart_id = rid AND line.deleted_at IS NULL;

    UPDATE public.cart AS cart
    SET email = coalesce(guest_email, cart.email), updated_at = now(),
        metadata = cart.metadata || jsonb_build_object(
            'version', (cart.metadata->>'version')::bigint + 1,
            'details', body,
            'pricing_promotion', prices->'promotion_id',
            'pricing_applied', prices->'applied',
            'pricing_promotion_code', prices->'applied'->'code',
            'pricing_line_discounts', prices->'applied'->'line_discounts',
            'pricing_shipping_discount', prices->'applied'->'shipping_discount',
            'pricing_line_taxes', prices->'line_taxes',
            'quote', prices->'quote'
        )
    WHERE cart.id = rid;

    PERFORM shop.persist_line_taxes(t, rid);
    RETURN shop.cart_get(t, who, rid, '{}'::jsonb);
END;
$$;
