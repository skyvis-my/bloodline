INSERT INTO public.region (id, name, currency_code)
VALUES ('reg_us', 'United States', 'usd') ON CONFLICT (id) DO NOTHING;

INSERT INTO public.region_country (iso_2, iso_3, num_code, name, display_name, region_id)
VALUES ('us', 'usa', '840', 'UNITED STATES', 'United States', 'reg_us')
ON CONFLICT (iso_2) DO NOTHING;

INSERT INTO public.payment_provider (id)
VALUES ('pp_system_default') ON CONFLICT (id) DO NOTHING;

INSERT INTO public.region_payment_provider (region_id, payment_provider_id, id)
VALUES ('reg_us', 'pp_system_default', 'rpp_us_offline')
ON CONFLICT (region_id, payment_provider_id) DO NOTHING;

CREATE FUNCTION shop.store_regions(t text) RETURNS SETOF public.region
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT r.*
    FROM public.region r
    JOIN public.currency c ON c.code = r.currency_code AND c.deleted_at IS NULL AND c.decimal_digits = 2
    WHERE r.deleted_at IS NULL
      AND (r.metadata->>'tenant' = t OR (r.id = 'reg_us' AND r.metadata->>'tenant' IS NULL));
$$;

CREATE FUNCTION shop.store_region(t text, region_key text) RETURNS public.region
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT r.* FROM shop.store_regions(t) r
    WHERE region_key IN (r.id, r.metadata->>'external_id')
    ORDER BY (r.id = region_key) DESC, r.id
    LIMIT 1;
$$;

CREATE FUNCTION shop.region_countries(area public.region) RETURNS SETOF text
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT c.iso_2 FROM public.region_country c
    WHERE c.deleted_at IS NULL AND (
        c.region_id = area.id OR area.metadata->>'country' = c.iso_2 OR area.metadata->'countries' ? c.iso_2
    );
$$;

CREATE FUNCTION shop.cart_pricing_region(held public.cart, destination text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    t text := held.metadata->>'tenant';
    area text;
BEGIN
    IF held.region_id IS NOT NULL THEN
        SELECT r.id INTO area FROM shop.store_regions(t) r
        WHERE r.id = held.region_id AND r.currency_code = held.currency_code
          AND (destination IN (SELECT shop.region_countries(r))
               OR NOT EXISTS (SELECT FROM shop.region_countries(r)));
        IF NOT FOUND THEN PERFORM shop.reject(400); END IF;
        RETURN area;
    END IF;

    -- Carts created without a region keep the original destination lookup.
    SELECT r.id INTO area FROM shop.store_regions(t) r
    WHERE r.metadata->>'tenant' = t AND r.currency_code = held.currency_code
      AND destination IN (SELECT shop.region_countries(r))
    ORDER BY r.updated_at DESC, r.id LIMIT 1;
    RETURN coalesce(area, CASE WHEN destination = 'us' THEN 'reg_us' END);
END;
$$;

CREATE FUNCTION shop.region_providers(region_key text, aliases boolean DEFAULT false) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object('id', provider.alias) ORDER BY provider.alias DESC), '[]'::jsonb)
    FROM (
        SELECT DISTINCT CASE WHEN NOT aliases THEN p.id WHEN p.id = 'pp_external' THEN 'external' ELSE 'offline' END AS alias
        FROM public.region_payment_provider link
        JOIN public.payment_provider p ON p.id = link.payment_provider_id
            AND p.deleted_at IS NULL AND p.is_enabled
        WHERE link.region_id = region_key AND link.deleted_at IS NULL
          AND p.id IN ('offline', 'pp_system_default', 'pp_external')
    ) provider;
$$;

CREATE FUNCTION shop.region_doc(area public.region, expanded boolean) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('id', coalesce(area.metadata->>'external_id', area.id),
        'country_code', countries.ids[1], 'countries', coalesce(to_jsonb(countries.ids), '[]'::jsonb),
        'currency_code', area.currency_code)
        || CASE WHEN expanded THEN jsonb_build_object('payment_providers', shop.region_providers(area.id))
                ELSE '{}'::jsonb END
    FROM (SELECT array_agg(country ORDER BY country) AS ids FROM shop.region_countries(area) country) countries;
$$;

CREATE FUNCTION shop.region_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    regions jsonb;
BEGIN
    IF coalesce(body, '{}'::jsonb) NOT IN ('{}'::jsonb, '{"fields":"*payment_providers"}'::jsonb) THEN
        PERFORM shop.reject(400);
    END IF;
    SELECT coalesce(jsonb_agg(shop.region_doc(r, body ? 'fields')
        ORDER BY (r.id = 'reg_us') DESC, coalesce(r.metadata->>'external_id', r.id)), '[]'::jsonb)
    INTO regions FROM shop.store_regions(t) r;
    RETURN jsonb_build_object('regions', regions, 'count', jsonb_array_length(regions));
END;
$$;

CREATE FUNCTION shop.region_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    area public.region := shop.store_region(t, rid);
BEGIN
    IF coalesce(body, '{}'::jsonb) NOT IN ('{}'::jsonb, '{"fields":"*payment_providers"}'::jsonb) THEN
        PERFORM shop.reject(400);
    END IF;
    IF area.id IS NULL THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('region', shop.region_doc(area, body ? 'fields'));
END;
$$;

CREATE FUNCTION shop.provider_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    providers jsonb := shop.region_providers('reg_us', true);
BEGIN
    RETURN jsonb_build_object('payment_providers', providers, 'count', jsonb_array_length(providers));
END;
$$;
