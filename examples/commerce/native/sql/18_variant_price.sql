CREATE FUNCTION shop.variant_base_price(variant_key text, currency text)
RETURNS TABLE (id text, price_set_id text, amount numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT price.id, price.price_set_id, price.amount
    FROM public.product_variant v
    JOIN public.product_variant_price_set link ON link.variant_id = v.id AND link.deleted_at IS NULL
    JOIN public.price_set prices ON prices.id = link.price_set_id AND prices.deleted_at IS NULL
    JOIN public.price price ON price.price_set_id = prices.id AND price.deleted_at IS NULL
        AND price.currency_code = currency AND price.price_list_id IS NULL
        AND price.id = 'price_' || CASE WHEN v.id = 'variant_' || v.product_id
                                       THEN v.product_id ELSE v.id END
    WHERE v.id = variant_key AND v.deleted_at IS NULL;
$$;
