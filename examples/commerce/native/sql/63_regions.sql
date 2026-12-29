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

CREATE FUNCTION shop.region_providers() RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object('id',
        CASE provider.id WHEN 'pp_external' THEN 'external' ELSE 'offline' END)
        ORDER BY provider.id = 'pp_external'), '[]'::jsonb)
    FROM public.region r
    JOIN public.region_payment_provider link ON link.region_id = r.id AND link.deleted_at IS NULL
    JOIN public.payment_provider provider ON provider.id = link.payment_provider_id
        AND provider.deleted_at IS NULL AND provider.is_enabled
    WHERE r.id = 'reg_us' AND r.deleted_at IS NULL AND provider.id IN ('pp_system_default', 'pp_external');
$$;

CREATE FUNCTION shop.region_doc(body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    IF coalesce(body, '{}'::jsonb) NOT IN ('{}'::jsonb, '{"fields":"*payment_providers"}'::jsonb) THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT jsonb_build_object('id', r.id, 'country_code', c.iso_2) INTO result
    FROM public.region r
    JOIN public.region_country c ON c.region_id = r.id AND c.iso_2 = 'us' AND c.deleted_at IS NULL
    WHERE r.id = 'reg_us' AND r.deleted_at IS NULL;

    IF body ? 'fields' THEN
        result := result || jsonb_build_object('payment_providers', shop.region_providers());
    END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.region_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    region jsonb := shop.region_doc(body);
BEGIN
    IF region IS NULL THEN
        RETURN jsonb_build_object('regions', '[]'::jsonb, 'count', 0);
    END IF;
    RETURN jsonb_build_object('regions', jsonb_build_array(region), 'count', 1);
END;
$$;

CREATE FUNCTION shop.region_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    region jsonb := shop.region_doc(body);
BEGIN
    IF region IS NULL OR rid IS DISTINCT FROM region->>'id' THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN jsonb_build_object('region', region);
END;
$$;

CREATE FUNCTION shop.provider_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    providers jsonb := shop.region_providers();
BEGIN
    RETURN jsonb_build_object('payment_providers', providers, 'count', jsonb_array_length(providers));
END;
$$;
