CREATE FUNCTION shop.lock_delivery_policy(t text, writing boolean) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    lock_id bigint := hashtextextended('pricing:delivery:' || t, 0);
BEGIN
    IF writing THEN
        PERFORM pg_advisory_xact_lock(lock_id);
    ELSE
        PERFORM pg_advisory_xact_lock_shared(lock_id);
    END IF;
END;
$$;

CREATE FUNCTION shop.delivery_rule_matches(actual jsonb, comparison text, target jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    actual_text text := actual #>> '{}';
    target_text text := target #>> '{}';
    member boolean;
BEGIN
    IF actual IS NULL OR target IS NULL THEN RETURN false; END IF;
    IF jsonb_typeof(actual) = 'number' THEN
        IF target_text COLLATE "C" !~ '^[0-9]{1,12}(\.[0-9]{1,6})?$' THEN RETURN false; END IF;
        RETURN CASE comparison
            WHEN 'eq' THEN actual_text::numeric = target_text::numeric
            WHEN 'ne' THEN actual_text::numeric <> target_text::numeric
            WHEN 'lt' THEN actual_text::numeric < target_text::numeric
            WHEN 'lte' THEN actual_text::numeric <= target_text::numeric
            WHEN 'gt' THEN actual_text::numeric > target_text::numeric
            WHEN 'gte' THEN actual_text::numeric >= target_text::numeric
            ELSE false END;
    END IF;
    IF comparison IN ('in', 'nin') AND jsonb_typeof(target) = 'array' THEN
        member := target ? actual_text;
        RETURN member = (comparison = 'in');
    END IF;
    IF jsonb_typeof(target) IS DISTINCT FROM 'string' THEN RETURN false; END IF;
    RETURN CASE comparison
        WHEN 'eq' THEN actual_text = target_text
        WHEN 'ne' THEN actual_text <> target_text
        ELSE false END;
END;
$$;

CREATE FUNCTION shop.delivery_postal_matches(postal text, rule jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF postal IS NULL OR octet_length(postal) NOT BETWEEN 1 AND 64
       OR rule->>'type' IS DISTINCT FROM 'regex'
       OR jsonb_typeof(rule->'exp') IS DISTINCT FROM 'string'
       OR octet_length(rule->>'exp') NOT BETWEEN 1 AND 128 THEN RETURN false; END IF;
    RETURN postal COLLATE "C" ~ ('^(?:' || (rule->>'exp') || ')$');
EXCEPTION WHEN invalid_regular_expression THEN
    RETURN false;
END;
$$;

CREATE FUNCTION shop.delivery_options(held public.cart, details jsonb, subtotal numeric, area text,
    selected text DEFAULT NULL)
RETURNS TABLE(option jsonb) LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    t text := held.metadata->>'tenant';
    destination text := details->>'country';
    dest_province text := details->>'province';
    dest_city text;
    postal text;
BEGIN
    SELECT a.city, a.postal_code INTO dest_city, postal FROM public.cart_address a
    WHERE a.id = held.shipping_address_id AND a.deleted_at IS NULL
      AND a.country_code = destination AND a.address_1 = details->>'address'
      AND shop.tax_province(a.province) IS NOT DISTINCT FROM dest_province;

    RETURN QUERY
    SELECT jsonb_build_object('id', shop.shipping_option_external(t, o.id), 'name', o.name,
        'amount', priced.amount, 'country_code', destination)
    FROM public.shipping_option o
    JOIN public.service_zone z ON z.id = o.service_zone_id AND z.deleted_at IS NULL
    JOIN public.fulfillment_set s ON s.id = z.fulfillment_set_id AND s.metadata->>'tenant' = t
        AND s.deleted_at IS NULL AND s.type = 'shipping'
    JOIN public.shipping_option_type kind ON kind.id = o.shipping_option_type_id AND kind.deleted_at IS NULL
    CROSS JOIN LATERAL (
        SELECT p.amount::bigint AS amount
        FROM public.shipping_option_price_set link
        JOIN public.price_set ps ON ps.id = link.price_set_id AND ps.deleted_at IS NULL
        JOIN public.price p ON p.price_set_id = ps.id AND p.currency_code = held.currency_code
            AND p.deleted_at IS NULL AND p.price_list_id IS NULL
        WHERE link.shipping_option_id = o.id AND link.deleted_at IS NULL
          AND p.amount BETWEEN 0 AND 100000000 AND p.amount = trunc(p.amount)
          AND NOT EXISTS (
            SELECT FROM public.price_rule r
            WHERE r.price_id = p.id AND r.deleted_at IS NULL AND (
                CASE r.attribute
                    WHEN 'region_id' THEN r.operator = 'eq' AND area IN (r.value, shop.pid(t, r.value))
                    WHEN 'item_total' THEN shop.delivery_rule_matches(to_jsonb(subtotal), r.operator, to_jsonb(r.value))
                    WHEN 'item_total_ne' THEN r.operator = 'eq' AND
                        shop.delivery_rule_matches(to_jsonb(subtotal), 'ne', to_jsonb(r.value))
                    ELSE false END
            ) IS NOT TRUE
          )
        ORDER BY EXISTS (SELECT FROM public.price_rule r
                   WHERE r.price_id = p.id AND r.attribute = 'region_id' AND r.deleted_at IS NULL) DESC,
            coalesce(p.rules_count, 0) DESC, p.created_at DESC, p.id COLLATE "C"
        LIMIT 1
    ) priced
    WHERE o.metadata->>'tenant' = t AND o.deleted_at IS NULL AND o.price_type = 'flat'
      AND (selected IS NULL OR o.id = shop.pid(t, selected))
      AND shop.shipping_option_external(t, o.id) IS NOT NULL
      AND (CASE WHEN s.id = shop.pid(t, ':shipping-legacy')
          THEN o.metadata->>'legacy_country' = destination
          ELSE EXISTS (
              SELECT FROM public.geo_zone g
              WHERE g.service_zone_id = z.id AND g.deleted_at IS NULL AND g.country_code = destination
                AND (g.type = 'country' OR
                    (regexp_replace(lower(g.province_code COLLATE "C"), '^' || destination || '-', '') =
                     regexp_replace(dest_province, '^' || destination || '-', '')
                     AND (g.type = 'province' OR
                         (lower(btrim(g.city) COLLATE "C") = lower(btrim(dest_city) COLLATE "C")
                          AND (g.type = 'city' OR shop.delivery_postal_matches(postal, g.postal_expression))))))
          )
          AND EXISTS (
              SELECT FROM public.fulfillment_provider p
              WHERE p.id = o.provider_id AND p.is_enabled AND p.deleted_at IS NULL
          )
          AND EXISTS (
              SELECT FROM public.shipping_profile profile
              WHERE profile.id = o.shipping_profile_id AND profile.deleted_at IS NULL
                AND shop.shipping_registry_tenant(profile.id) = t
          )
          AND NOT EXISTS (
              SELECT FROM public.cart_line_item l
              JOIN public.product_shipping_profile pp ON pp.product_id = l.product_id AND pp.deleted_at IS NULL
              WHERE l.cart_id = held.id AND l.deleted_at IS NULL AND l.requires_shipping
                AND pp.shipping_profile_id IS DISTINCT FROM o.shipping_profile_id
          )
          AND (NOT EXISTS (
              SELECT FROM public.location_fulfillment_set lf
              WHERE lf.fulfillment_set_id = s.id AND lf.deleted_at IS NULL
          ) OR EXISTS (
              SELECT FROM shop.stock_locations(t, CASE WHEN held.sales_channel_id IS NOT NULL
                  THEN ARRAY[held.sales_channel_id] END) location
              JOIN public.location_fulfillment_set lf ON lf.stock_location_id = location.location_id
                  AND lf.fulfillment_set_id = s.id AND lf.deleted_at IS NULL
              JOIN public.location_fulfillment_provider lp ON lp.stock_location_id = location.location_id
                  AND lp.fulfillment_provider_id = o.provider_id AND lp.deleted_at IS NULL
          ))
      END)
      AND NOT EXISTS (
          SELECT FROM public.shipping_option_rule r
          WHERE r.shipping_option_id = o.id AND r.deleted_at IS NULL
            AND NOT shop.delivery_rule_matches(
                CASE r.attribute
                    WHEN 'country' THEN to_jsonb(destination)
                    WHEN 'currency' THEN to_jsonb(held.currency_code)
                    WHEN 'currency_code' THEN to_jsonb(held.currency_code)
                    WHEN 'item_total' THEN to_jsonb(subtotal)
                    WHEN 'enabled_in_store' THEN to_jsonb('true'::text)
                    WHEN 'is_return' THEN to_jsonb('false'::text)
                    ELSE NULL END,
                r.operator, r.value)
      );
END;
$$;

CREATE FUNCTION shop.ground_option(destination text, net numeric) RETURNS jsonb
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('id', 'ground', 'amount', CASE WHEN net >= 3000 THEN 0 ELSE 300 END,
        'country_code', destination)
$$;

CREATE FUNCTION shop.delivery_option(held public.cart, details jsonb, subtotal numeric, net numeric, area text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    selected text := details->>'option_id';
    priced jsonb;
    matches jsonb[];
BEGIN
    -- An explicit choice must remain eligible. Carts from the original example
    -- can keep using its Ground tariff without a configured delivery method.
    IF held.currency_code = 'usd' AND (selected IS NULL OR selected = 'ground' AND NOT EXISTS (
        SELECT FROM public.shipping_option o WHERE o.id = shop.pid(held.metadata->>'tenant', 'ground')
            AND o.metadata->>'tenant' = held.metadata->>'tenant'
    )) THEN
        RETURN shop.ground_option(details->>'country', net);
    END IF;
    IF selected IS NOT NULL THEN
        SELECT option INTO priced FROM shop.delivery_options(held, details, subtotal, area, selected);
        IF FOUND THEN RETURN priced; END IF;
    ELSE
        SELECT ARRAY(SELECT option FROM shop.delivery_options(held, details, subtotal, area) LIMIT 2)
        INTO matches;
        IF cardinality(matches) = 1 THEN RETURN matches[1]; END IF;
    END IF;
    PERFORM shop.reject(400);
    RETURN NULL;
END;
$$;

CREATE FUNCTION shop.delivery_details(held public.cart) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    details jsonb := held.metadata->'details';
BEGIN
    IF jsonb_typeof(details) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(404); END IF;
    RETURN details;
END;
$$;

CREATE FUNCTION shop.delivery_select(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF NOT shop.shipping_option_item_id(body, 'option_id') OR body - 'option_id' <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN shop.quote(t, who, rid, shop.delivery_details(shop.owned(t, who, rid)) || body);
END;
$$;

CREATE FUNCTION shop.delivery_taxes(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF body <> '{}' THEN PERFORM shop.reject(400); END IF;
    RETURN shop.quote(t, who, rid, shop.delivery_details(shop.owned(t, who, rid)));
END;
$$;

CREATE FUNCTION shop.delivery_add(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    details jsonb;
    code text := body->>'code';
BEGIN
    IF body ? 'promo_codes' AND body - 'promo_codes' = '{}'::jsonb THEN
        RETURN shop.cart_change_promotion_codes(t, who, rid, 'add', body->'promo_codes');
    END IF;
    IF jsonb_typeof(body->'code') IS DISTINCT FROM 'string' OR code = '' OR body - 'code' <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;
    details := shop.delivery_details(shop.owned(t, who, rid));
    IF details ? 'coupons' THEN
        IF NOT (details->'coupons') ? code THEN
            details := jsonb_set(details, '{coupons}', (details->'coupons') || to_jsonb(code));
        END IF;
    ELSE
        details := details || jsonb_build_object('coupon', code);
    END IF;
    RETURN shop.quote(t, who, rid, details);
END;
$$;

CREATE FUNCTION shop.delivery_clear(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    details jsonb;
BEGIN
    IF body ? 'promo_codes' AND body - 'promo_codes' = '{}'::jsonb THEN
        RETURN shop.cart_change_promotion_codes(t, who, rid, 'remove', body->'promo_codes');
    END IF;
    IF body <> '{}' THEN PERFORM shop.reject(400); END IF;
    details := shop.delivery_details(shop.owned(t, who, rid));
    IF details ? 'coupons' THEN
        details := jsonb_set(details, '{coupons}', '[]');
    ELSE
        details := details || '{"coupon":""}';
    END IF;
    RETURN shop.quote(t, who, rid, details);
END;
$$;

CREATE FUNCTION shop.options_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    held public.cart;
    details jsonb;
    subtotal numeric;
    listed jsonb;
    fallback jsonb;
BEGIN
    IF body = '{}' THEN
        RETURN jsonb_build_object('shipping_options', jsonb_build_array(shop.ground_option('us', 0)));
    END IF;
    IF jsonb_typeof(body->'cart_id') IS DISTINCT FROM 'string'
       OR body->>'cart_id' = '' OR body - 'cart_id' <> '{}' THEN PERFORM shop.reject(400); END IF;
    held := shop.owned_read(t, who, body->>'cart_id');
    details := shop.delivery_details(held);
    subtotal := (shop.pricing_snapshot(held, details, true)->>'subtotal')::numeric;
    SELECT coalesce(jsonb_agg(option ORDER BY option->>'id' COLLATE "C"), '[]') INTO listed
    FROM shop.delivery_options(held, details, subtotal,
        shop.cart_pricing_region(held, details->>'country'));
    fallback := shop.ground_option(details->>'country', CASE WHEN (held.metadata->'quote'->>'subtotal')::numeric =
        subtotal THEN subtotal
        - (held.metadata->'quote'->>'discount')::numeric
        + coalesce((held.metadata->>'pricing_shipping_discount')::numeric, 0)
        ELSE subtotal END);
    IF held.currency_code = 'usd' AND NOT EXISTS (SELECT FROM public.shipping_option o
        WHERE o.id = shop.pid(t, 'ground') AND o.metadata->>'tenant' = t) THEN
        listed := jsonb_build_array(fallback) || listed;
    END IF;
    RETURN jsonb_build_object('shipping_options', listed);
END;
$$;

CREATE FUNCTION shop.calculate(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    held public.cart;
    details jsonb;
    quote jsonb;
BEGIN
    IF NOT shop.shipping_option_item_id(jsonb_build_object('id', rid), 'id') THEN PERFORM shop.reject(404); END IF;
    IF jsonb_typeof(body->'cart_id') IS DISTINCT FROM 'string'
       OR body->>'cart_id' = '' OR body - 'cart_id' <> '{}' THEN PERFORM shop.reject(400); END IF;
    held := shop.owned_read(t, who, body->>'cart_id');
    details := shop.delivery_details(held) || jsonb_build_object('option_id', rid);
    BEGIN
        quote := shop.pricing_snapshot(held, details)->'quote';
    EXCEPTION WHEN SQLSTATE 'BC400' THEN
        PERFORM shop.reject(404);
    END;
    RETURN jsonb_build_object('shipping_option',
        jsonb_build_object('id', rid, 'amount', quote->'shipping'));
END;
$$;
