
SET search_path = market, pg_catalog;

CREATE FUNCTION market.translation_fields(active jsonb, retired jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
    SELECT jsonb_typeof(active) = 'array' AND jsonb_typeof(retired) = 'array'
        AND jsonb_array_length(active) BETWEEN 1 AND 8
        AND jsonb_array_length(retired) <= 8
        AND active <@ '["title", "name", "label", "description"]'::jsonb
        AND retired <@ '["title", "name", "label", "description"]'::jsonb
        AND (SELECT count(*) FROM jsonb_array_elements_text(active))
            = (SELECT count(DISTINCT x) FROM jsonb_array_elements_text(active) AS x)
        AND (SELECT count(*) FROM jsonb_array_elements_text(retired))
            = (SELECT count(DISTINCT x) FROM jsonb_array_elements_text(retired) AS x)
        AND NOT EXISTS (SELECT FROM jsonb_array_elements(active) a
            JOIN jsonb_array_elements(retired) r ON a.value = r.value)
$$;

CREATE TABLE market.translation_settings (
    tenant          text    NOT NULL,
    entity_type     text    NOT NULL,
    fields          jsonb   NOT NULL,
    inactive_fields jsonb   NOT NULL DEFAULT '[]'::jsonb,
    is_active       boolean NOT NULL DEFAULT true,
    created_at      timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at      timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, entity_type),
    CHECK (btrim(tenant) <> ''),
    CHECK (entity_type COLLATE "C" ~ '^[a-z][a-z0-9_]{0,31}$'),
    CHECK (market.translation_fields(fields, inactive_fields))
);
