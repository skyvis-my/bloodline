SET search_path = market, pg_catalog;

-- A priced destination carries a currency and a rate; a tax region carries neither, so both
-- shapes can share the registry the tax provider is evidenced against.
ALTER TABLE market.zones ALTER COLUMN name DROP NOT NULL,
    ALTER COLUMN currency DROP NOT NULL,
    ALTER COLUMN rate SET DEFAULT 0;

ALTER TABLE market.zones
    ADD COLUMN province_code text CHECK (province_code IS NULL
        OR province_code COLLATE "C" ~ '^[a-z][a-z0-9_-]{0,13}$'),
    ADD COLUMN parent_id text,
    ADD COLUMN provider_id text CHECK (provider_id IS NULL
        OR provider_id COLLATE "C" ~ '^[a-z][a-z0-9_-]{0,63}$'),
    ADD COLUMN metadata jsonb CHECK (metadata IS NULL OR jsonb_typeof(metadata) = 'object'),
    ADD COLUMN created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    ADD COLUMN updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP;

ALTER TABLE market.zones ADD CONSTRAINT zone_child_provider
    CHECK (parent_id IS NULL OR provider_id IS NULL);
ALTER TABLE market.zones ADD CONSTRAINT zone_child_province
    CHECK (parent_id IS NULL OR province_code IS NOT NULL);
ALTER TABLE market.zones ADD CONSTRAINT zone_parent_region FOREIGN KEY (tenant, parent_id)
    REFERENCES market.zones (tenant, id) ON DELETE CASCADE;

CREATE UNIQUE INDEX tax_region_country ON market.zones (tenant, country)
    WHERE currency IS NULL AND province_code IS NULL;
CREATE UNIQUE INDEX tax_region_province ON market.zones (tenant, country, province_code)
    WHERE currency IS NULL;
