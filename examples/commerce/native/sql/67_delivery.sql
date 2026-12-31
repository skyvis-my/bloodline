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

-- A publishable key marks a Medusa-shaped Store request. Keyless callers keep the
-- original Ground tariff, so the sample storefront and internal SQL readers are unchanged.
CREATE FUNCTION shop.delivery_store_keyed() RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(nullif(current_setting('shop.store_key', true), ''), '') <> ''
$$;

-- Options are listed before an address exists, so a cart without a destination keeps
-- the region it was created with. Only a single-country region can name one country.
CREATE FUNCTION shop.delivery_context(held public.cart, details jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    area public.region;
    country text;
BEGIN
    IF details ? 'country' OR held.region_id IS NULL THEN RETURN details; END IF;
    SELECT r.* INTO area FROM public.region r
    WHERE r.id = held.region_id AND r.metadata->>'tenant' = held.metadata->>'tenant'
      AND r.deleted_at IS NULL AND r.currency_code = held.currency_code;
    IF NOT FOUND THEN RETURN details; END IF;
    SELECT min(code) INTO country FROM shop.region_countries(area) code HAVING count(*) = 1;
    RETURN CASE WHEN country IS NULL THEN details
        ELSE details || jsonb_build_object('country', country) END;
END
$$;

-- Report the same tax inclusion the quote used: the cart's region first, then its currency.
CREATE FUNCTION shop.delivery_tax_inclusive(t text, area text, currency text) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE found boolean;
BEGIN
    SELECT pref.is_tax_inclusive INTO found FROM public.price_preference pref
    WHERE pref.deleted_at IS NULL AND (
        (pref.attribute = shop.pid(t, 'region_id') AND (pref.value = area
            OR pref.value = (SELECT r.metadata->>'external_id' FROM public.region r
                WHERE r.id = area AND r.deleted_at IS NULL)))
        OR (pref.attribute = shop.pid(t, 'currency_code') AND lower(pref.value) = currency))
    ORDER BY (pref.attribute = shop.pid(t, 'region_id')) DESC, pref.id LIMIT 1;
    RETURN coalesce(found, false);
END
$$;

-- An option is short when a component the cart needs cannot be covered at the locations
-- its own fulfillment set serves.
CREATE FUNCTION shop.delivery_insufficient(t text, cart_key text, sites text[]) RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM (
            SELECT stock.item_id, sum(stock.required) AS required
            FROM shop.cart_stock(t, cart_key) stock
            WHERE stock.item_id IS NOT NULL AND NOT stock.allow_backorder
            GROUP BY stock.item_id
        ) wanted
        LEFT JOIN (
            SELECT shelf.item_id, sum(shelf.available) AS available
            FROM shop.stock_levels(sites) shelf
            GROUP BY shelf.item_id
        ) covered ON covered.item_id = wanted.item_id
        WHERE wanted.required > coalesce(covered.available, 0)
    )
$$;

-- A calculated option has no price rows: the fulfillment provider returns the amount at
-- request time. Market has no provider hop yet, so this reproduces the rate that
-- upstream/fulfillment/fulfillment-manual-calculated charges, which is the only contract the
-- parity suite can assert against. Items are scoped to the option's own shipping profile, and
-- the amount is fractional minor units because the provider rate is.
CREATE FUNCTION shop.delivery_calculated_amount(held public.cart, o public.shipping_option)
RETURNS numeric LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(sum(l.quantity), 0)
        * coalesce(nullif(o.metadata->>'calculated_rate', '')::numeric, 1.5)
        * coalesce(nullif(o.metadata->'calculated_currency'->>lower(held.currency_code), '')::numeric,
            CASE WHEN lower(held.currency_code) = 'dkk' THEN 2 ELSE 1 END)
    FROM public.cart_line_item l
    JOIN public.product_shipping_profile pp ON pp.product_id = l.product_id AND pp.deleted_at IS NULL
    WHERE l.cart_id = held.id AND l.deleted_at IS NULL AND l.requires_shipping
      AND pp.shipping_profile_id = o.shipping_profile_id
$$;

CREATE FUNCTION shop.delivery_options(held public.cart, details jsonb, subtotal numeric, area text,
    selected text DEFAULT NULL, listed boolean DEFAULT false)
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
        'provider_id', o.provider_id, 'country_code', destination)
      || CASE WHEN priced.unpriced THEN '{}'::jsonb ELSE jsonb_build_object('amount', priced.amount) END
      || CASE WHEN NOT listed THEN '{}'::jsonb ELSE jsonb_build_object(
            'price_type', o.price_type,
            'is_tax_inclusive', tariff.tax,
            'calculated_price', CASE WHEN priced.unpriced THEN NULL ELSE jsonb_build_object(
                'calculated_amount', priced.amount, 'original_amount', priced.amount,
                'is_calculated_price_tax_inclusive', tariff.tax) END,
            'insufficient_inventory', shop.delivery_insufficient(t, held.id, places.sites))
        || CASE WHEN priced.unpriced THEN jsonb_build_object('prices', '[]'::jsonb)
            ELSE '{}'::jsonb END END
    FROM public.shipping_option o
    JOIN public.service_zone z ON z.id = o.service_zone_id AND z.deleted_at IS NULL
    JOIN public.fulfillment_set s ON s.id = z.fulfillment_set_id AND s.metadata->>'tenant' = t
        AND s.deleted_at IS NULL AND s.type IN ('shipping','pickup')
    JOIN public.shipping_option_type kind ON kind.id = o.shipping_option_type_id AND kind.deleted_at IS NULL
    CROSS JOIN LATERAL (
        -- A calculated option is priced by the provider only when a caller named it; a listing
        -- reports it unpriced, the way upstream does before /calculate runs.
        SELECT CASE WHEN o.price_type = 'calculated'
                THEN CASE WHEN selected IS NOT NULL
                    THEN shop.delivery_calculated_amount(held, o) END
                ELSE (
                    SELECT p.amount::bigint
                    FROM public.shipping_option_price_set link
                    JOIN public.price_set ps ON ps.id = link.price_set_id AND ps.deleted_at IS NULL
                    JOIN public.price p ON p.price_set_id = ps.id
                        AND p.currency_code = held.currency_code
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
                ) END AS amount,
            o.price_type = 'calculated' AND selected IS NULL AS unpriced
    ) priced
    CROSS JOIN LATERAL (SELECT shop.delivery_tax_inclusive(t, area, held.currency_code) AS tax) tariff
    CROSS JOIN LATERAL (
        SELECT coalesce(array_agg(lf.stock_location_id), '{}'::text[]) AS sites
        FROM public.location_fulfillment_set lf
        JOIN shop.stock_locations(t, CASE WHEN held.sales_channel_id IS NOT NULL
            THEN ARRAY[held.sales_channel_id] END) served ON served.location_id = lf.stock_location_id
        WHERE lf.fulfillment_set_id = s.id AND lf.deleted_at IS NULL
    ) places
    WHERE o.metadata->>'tenant' = t AND o.deleted_at IS NULL
      AND (o.price_type = 'flat' OR (o.price_type = 'calculated' AND (listed OR selected IS NOT NULL)))
      AND (priced.unpriced OR priced.amount IS NOT NULL)
      AND coalesce(o.metadata->>'is_return','false') = 'false'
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
          -- Upstream scopes a calculated option to its own profile's items and lets the methods
          -- for different profiles stack on one cart, so a cart spanning profiles must still
          -- offer each option that carries at least one of its lines. Flat options keep the
          -- stricter single-profile rule that existing carts depend on.
          AND (o.price_type <> 'calculated' OR EXISTS (
              SELECT FROM public.cart_line_item l
              JOIN public.product_shipping_profile pp ON pp.product_id = l.product_id AND pp.deleted_at IS NULL
              WHERE l.cart_id = held.id AND l.deleted_at IS NULL AND l.requires_shipping
                AND pp.shipping_profile_id = o.shipping_profile_id
          ))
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

CREATE FUNCTION shop.delivery_option(held public.cart, details jsonb, subtotal numeric, net numeric,
    area text, taxes_only boolean DEFAULT false)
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
        SELECT option INTO priced FROM shop.delivery_options(held, details, net, area, selected);
        IF FOUND THEN RETURN priced; END IF;
    ELSE
        SELECT ARRAY(SELECT option FROM shop.delivery_options(held, details, net, area) LIMIT 2)
        INTO matches;
        IF cardinality(matches) = 1 THEN RETURN matches[1]; END IF;
        -- A tax recalculation carries the destination the cart already holds. When nothing is
        -- selected and the listing is ambiguous there is no tariff to choose, so it quotes no
        -- shipping instead of refusing a choice the caller never asked it to make.
        IF taxes_only THEN RETURN jsonb_build_object('id', NULL, 'amount', 0); END IF;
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
DECLARE
    held public.cart;
    option_key text := body->>'option_id';
    profile_key text;
BEGIN
    -- Upstream sends the provider data object with the selection. It round-trips back onto the
    -- shipping method, so it is retained per profile rather than passed on as quote input.
    IF NOT shop.shipping_option_item_id(body, 'option_id') OR (body - 'option_id' - 'data') <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'data' AND (jsonb_typeof(body->'data') IS DISTINCT FROM 'object'
       OR octet_length(body->>'data') > 2048) THEN PERFORM shop.reject(400); END IF;
    held := shop.owned(t, who, rid);
    IF EXISTS (
        SELECT FROM public.shipping_option o
        WHERE o.id = shop.pid(t, option_key) AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL
          AND o.price_type = 'flat' AND coalesce(o.metadata->>'is_return','false') = 'false'
          AND NOT EXISTS (
              SELECT FROM public.shipping_option_price_set link
              JOIN public.price p ON p.price_set_id = link.price_set_id AND p.deleted_at IS NULL
              WHERE link.shipping_option_id = o.id AND link.deleted_at IS NULL
                AND p.currency_code = held.currency_code AND p.price_list_id IS NULL
          )
    ) THEN RAISE SQLSTATE 'BC434' USING MESSAGE = option_key; END IF;
    SELECT o.shipping_profile_id INTO profile_key FROM public.shipping_option o
    WHERE o.id = shop.pid(t, option_key) AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL
      AND o.price_type = 'calculated' AND o.shipping_profile_id IS NOT NULL;
    IF FOUND THEN
        UPDATE public.cart SET updated_at = now(), metadata = metadata || jsonb_build_object(
            'delivery_choices',
            CASE WHEN jsonb_typeof(metadata->'delivery_choices') = 'object'
                THEN metadata->'delivery_choices' ELSE '{}'::jsonb END
            || jsonb_build_object(profile_key, jsonb_build_object('option_id', option_key,
                'data', coalesce(body->'data', '{}'::jsonb))))
        WHERE id = rid;
    END IF;
    RETURN shop.quote(t, who, rid, shop.delivery_details(held) || (body - 'data'));
END;
$$;

CREATE FUNCTION shop.delivery_taxes(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF body <> '{}' THEN PERFORM shop.reject(400); END IF;
    RETURN shop.quote(t, who, rid, shop.delivery_details(shop.owned(t, who, rid)), true);
END;
$$;

CREATE FUNCTION shop.delivery_add(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    details jsonb;
    code text := body->>'code';
BEGIN
    IF body ? 'promo_codes' AND body - 'promo_codes' = '{}'::jsonb THEN
        details := shop.cart_change_promotion_codes(t, who, rid,
            CASE WHEN body->'promo_codes' = '[]'::jsonb THEN 'replace' ELSE 'add' END, body->'promo_codes');
        RETURN jsonb_set(details, '{cart,skipped_promo_codes}', (
            SELECT coalesce(jsonb_agg(jsonb_build_object('code',r.code,'reason','promotion_limit_exceeded')
                ORDER BY r.position), '[]'::jsonb)
            FROM jsonb_array_elements_text(body->'promo_codes') WITH ORDINALITY r(code, position)
            JOIN public.promotion p ON p.code = t || ':' || r.code
              AND p.metadata#>>'{_bloodline,tenant}' = t AND p.deleted_at IS NULL
            WHERE p.used >= p."limit"
        ));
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
        -- Upstream validates the query before the store reads anything, so a keyed
        -- caller gets the field name back instead of the legacy Ground tariff.
        IF shop.delivery_store_keyed() THEN RAISE SQLSTATE 'BC454' USING MESSAGE = 'cart_id'; END IF;
        RETURN jsonb_build_object('shipping_options', jsonb_build_array(shop.ground_option('us', 0)));
    END IF;
    IF jsonb_typeof(body->'cart_id') IS DISTINCT FROM 'string'
       OR body->>'cart_id' = '' OR body - 'cart_id' <> '{}' THEN PERFORM shop.reject(400); END IF;
    held := shop.owned_read(t, who, body->>'cart_id');
    -- Options are listed before the caller quotes, so a fresh cart has no destination yet.
    -- Requiring one made the whole Store listing answer 404 instead of the unpriced options.
    details := shop.delivery_context(held, CASE
        WHEN jsonb_typeof(held.metadata->'details') = 'object' THEN held.metadata->'details'
        ELSE '{}'::jsonb END);
    subtotal := (shop.pricing_snapshot(held, details, true)->>'subtotal')::numeric;
    -- The listing follows the cart locale the same way the cart's shipping methods do, and
    -- translates at read time so a later locale change cannot leave a stale name in a quote.
    SELECT coalesce(jsonb_agg(
            option || jsonb_build_object('name', coalesce(
                shop.cart_translation(t, 'shipping_option', option->>'id', held.locale)->>'name',
                option->>'name'))
            ORDER BY option->>'id' COLLATE "C"), '[]') INTO listed
    FROM shop.delivery_options(held, details, subtotal,
        shop.cart_pricing_region(held, details->>'country'), NULL, true);
    fallback := shop.ground_option(details->>'country', CASE WHEN (held.metadata->'quote'->>'subtotal')::numeric =
        subtotal THEN subtotal
        - (held.metadata->'quote'->>'discount')::numeric
        + coalesce((held.metadata->>'pricing_shipping_discount')::numeric, 0)
        ELSE subtotal END);
    IF NOT shop.delivery_store_keyed() AND held.currency_code = 'usd'
       AND NOT EXISTS (SELECT FROM public.shipping_option o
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
    priced jsonb;
    area text;
BEGIN
    IF NOT shop.shipping_option_item_id(jsonb_build_object('id', rid), 'id') THEN PERFORM shop.reject(404); END IF;
    -- Upstream accepts an optional provider data object alongside cart_id and passes it to the
    -- fulfillment provider. Nothing here forwards it, so it is only shape-checked and dropped.
    IF jsonb_typeof(body->'cart_id') IS DISTINCT FROM 'string'
       OR body->>'cart_id' = '' OR (body - 'cart_id' - 'data') <> '{}'
       OR (body ? 'data' AND (jsonb_typeof(body->'data') IS DISTINCT FROM 'object'
           OR octet_length(body->>'data') > 2048)) THEN PERFORM shop.reject(400); END IF;
    held := shop.owned_read(t, who, body->>'cart_id');
    IF EXISTS (
        SELECT FROM public.shipping_option o
        WHERE o.id = shop.pid(t, rid) AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL
          AND o.price_type = 'calculated' AND coalesce(o.metadata->>'is_return','false') = 'false'
    ) THEN
        -- A calculated rate is a display-time provider call and persists nothing, so it must not
        -- run through the quote, which stores an integral shipping amount.
        details := shop.delivery_context(held, CASE
            WHEN jsonb_typeof(held.metadata->'details') = 'object' THEN held.metadata->'details'
            ELSE '{}'::jsonb END) || jsonb_build_object('option_id', rid);
        area := shop.cart_pricing_region(held, details->>'country');
        SELECT option INTO priced FROM shop.delivery_options(held, details,
            (shop.pricing_snapshot(held, details, true)->>'subtotal')::numeric, area, rid, true);
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        RETURN jsonb_build_object('shipping_option', priced
            - 'country_code' - 'insufficient_inventory'
            || jsonb_build_object('is_tax_inclusive', false,
                'calculated_price', jsonb_build_object('calculated_amount', priced->'amount',
                    'original_amount', priced->'amount',
                    'is_calculated_price_tax_inclusive', false)));
    END IF;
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
