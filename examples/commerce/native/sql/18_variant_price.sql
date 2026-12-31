CREATE FUNCTION shop.variant_base_price(variant_key text, currency text)
RETURNS TABLE (id text, price_set_id text, amount numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT price.id, price.price_set_id, price.amount
    FROM public.product_variant v
    JOIN public.product_variant_price_set link ON link.variant_id = v.id AND link.deleted_at IS NULL
    JOIN public.price_set prices ON prices.id = link.price_set_id AND prices.deleted_at IS NULL
    JOIN public.price price ON price.price_set_id = prices.id AND price.deleted_at IS NULL
        AND price.currency_code = currency AND price.price_list_id IS NULL
        AND coalesce(price.min_quantity, 1) = 1 AND price.max_quantity IS NULL
        AND coalesce(price.rules_count, 0) = 0
        AND price.amount BETWEEN 0 AND 92233720368547758.07
        AND price.amount = trunc(price.amount, 4)
    WHERE v.id = variant_key AND v.deleted_at IS NULL
      -- A nested variant's synthetic USD row is only a storage fallback.
      -- An explicit zero price is sellable, an absent price is not.
      AND (price.id <> 'price_' || v.id OR v.metadata->>'price_list_minor_units' IS DISTINCT FROM 'true'
           OR EXISTS (SELECT FROM public.price actual
               WHERE actual.price_set_id=price.price_set_id AND actual.deleted_at IS NULL
                 AND actual.id<>price.id AND actual.price_list_id IS NULL
                 AND actual.currency_code=currency AND coalesce(actual.rules_count,0)=0))
      AND NOT EXISTS (
          SELECT FROM public.price_rule rule
          WHERE rule.price_id = price.id AND rule.deleted_at IS NULL
      )
    ORDER BY (price.id = 'price_' || CASE WHEN v.id = 'variant_' || v.product_id
                                         THEN v.product_id ELSE v.id END) DESC,
        price.amount, price.id
    LIMIT 1;
$$;
