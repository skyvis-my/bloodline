SET search_path = market, pg_catalog;

-- Widens the translatable field registry to the fields the Admin translation settings
-- route accepts (Medusa marks product_variant.material translatable). The settings check
-- calls this function, so CREATE OR REPLACE is enough for rows already filed.
CREATE OR REPLACE FUNCTION market.translation_fields(active jsonb, retired jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
    SELECT jsonb_typeof(active) = 'array' AND jsonb_typeof(retired) = 'array'
        AND jsonb_array_length(active) BETWEEN 1 AND 8
        AND jsonb_array_length(retired) <= 8
        AND active <@ '["title", "name", "label", "description", "material"]'::jsonb
        AND retired <@ '["title", "name", "label", "description", "material"]'::jsonb
        AND (SELECT count(*) FROM jsonb_array_elements_text(active))
            = (SELECT count(DISTINCT x) FROM jsonb_array_elements_text(active) AS x)
        AND (SELECT count(*) FROM jsonb_array_elements_text(retired))
            = (SELECT count(DISTINCT x) FROM jsonb_array_elements_text(retired) AS x)
        AND NOT EXISTS (SELECT FROM jsonb_array_elements(active) a
            JOIN jsonb_array_elements(retired) r ON a.value = r.value)
$$;
