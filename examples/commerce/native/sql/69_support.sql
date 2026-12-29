INSERT INTO public.currency (code, symbol, symbol_native, decimal_digits, raw_rounding, name)
VALUES ('usd', '$', '$', 2, shop.raw(0), 'US Dollar') ON CONFLICT (code) DO NOTHING;

INSERT INTO public.locale (id, code, name)
VALUES ('locale_en', 'en', 'English') ON CONFLICT DO NOTHING;

INSERT INTO public.store (id, name)
VALUES ('store_demo', 'Demo'), ('store_second', 'Second') ON CONFLICT (id) DO NOTHING;

INSERT INTO public.store_currency (id, currency_code, is_default, store_id)
VALUES ('stcur_demo_usd', 'usd', true, 'store_demo'), ('stcur_second_usd', 'usd', true, 'store_second')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.store_locale (id, locale_code, store_id)
VALUES ('stloc_demo_en', 'en', 'store_demo'), ('stloc_second_en', 'en', 'store_second')
ON CONFLICT (id) DO NOTHING;

CREATE FUNCTION shop.currency_codes(t text) RETURNS TABLE (code text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT DISTINCT c.code
    FROM public.store s
    JOIN public.store_currency link ON link.store_id = s.id AND link.deleted_at IS NULL
    JOIN public.currency c ON c.code = link.currency_code AND c.deleted_at IS NULL
    WHERE s.id = 'store_' || t AND s.deleted_at IS NULL;
$$;

CREATE FUNCTION shop.currency_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN (SELECT jsonb_build_object('currencies', coalesce(jsonb_agg(
        jsonb_build_object('code', c.code) ORDER BY c.code), '[]'::jsonb), 'count', count(*))
        FROM shop.currency_codes(t) c);
END;
$$;

CREATE FUNCTION shop.currency_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (SELECT FROM shop.currency_codes(t) c WHERE c.code = rid) THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN jsonb_build_object('currency', jsonb_build_object('code', rid));
END;
$$;

CREATE FUNCTION shop.locale_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN (SELECT jsonb_build_object('locales', coalesce(jsonb_agg(
        jsonb_build_object('code', l.code, 'name', l.name) ORDER BY l.code), '[]'::jsonb))
        FROM public.locale l
        WHERE l.deleted_at IS NULL AND EXISTS (
            SELECT FROM public.store s
            JOIN public.store_locale link ON link.store_id = s.id AND link.deleted_at IS NULL
            WHERE s.id = 'store_' || t AND s.deleted_at IS NULL AND link.locale_code = l.code
        ));
END;
$$;

CREATE FUNCTION shop.option_rows(t text, option_key text)
RETURNS TABLE (id text, document jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT o.id, jsonb_build_object('id', o.id, 'values',
        coalesce(jsonb_agg(DISTINCT v.value ORDER BY v.value)
            FILTER (WHERE v.value IS NOT NULL), '[]'::jsonb))
    FROM public.product p
    JOIN public.product_product_option link ON link.product_id = p.id AND link.deleted_at IS NULL
    JOIN public.product_option o ON o.id = link.product_option_id AND o.deleted_at IS NULL
    LEFT JOIN public.product_product_option_value choice
      ON choice.product_product_option_id = link.id AND choice.deleted_at IS NULL
    LEFT JOIN public.product_option_value v
      ON v.id = choice.product_option_value_id AND v.option_id = o.id AND v.deleted_at IS NULL
    WHERE p.metadata->>'tenant' = t AND p.status = 'published' AND p.deleted_at IS NULL
      AND (option_key IS NULL OR o.id = option_key)
    GROUP BY o.id;
$$;

CREATE FUNCTION shop.option_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN (SELECT jsonb_build_object('product_options',
        coalesce(jsonb_agg(o.document ORDER BY o.id), '[]'::jsonb), 'count', count(*))
        FROM shop.option_rows(t, NULL) o);
END;
$$;

CREATE FUNCTION shop.option_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    IF rid IS NULL OR rid = '' THEN PERFORM shop.reject(404); END IF;
    SELECT jsonb_build_object('product_option', o.document) INTO result FROM shop.option_rows(t, rid) o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;
