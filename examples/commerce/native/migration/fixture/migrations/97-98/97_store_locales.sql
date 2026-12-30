ALTER TABLE market.locales ADD COLUMN display_name text
    CHECK (octet_length(display_name) BETWEEN 1 AND 128 AND btrim(display_name)<>'');
CREATE TABLE market.store_locales (
    tenant text NOT NULL,
    store_id text NOT NULL,
    locale_code text NOT NULL,
    position integer NOT NULL CHECK (position BETWEEN 1 AND 100),
    PRIMARY KEY (tenant,store_id,locale_code),
    UNIQUE (tenant,store_id,position),
    FOREIGN KEY (tenant,store_id) REFERENCES market.stores(tenant,id) ON DELETE CASCADE,
    FOREIGN KEY (tenant,locale_code) REFERENCES market.locales(tenant,locale)
);
CREATE FUNCTION market.supported_locales(t text, shop text) RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object('locale_code',locale_code) ORDER BY position),'[]')
    FROM market.store_locales WHERE tenant=t AND store_id=shop
$$;
