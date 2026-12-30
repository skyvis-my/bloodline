SET search_path = market, pg_catalog;

ALTER TABLE market.taxonomy ADD COLUMN metadata jsonb
    CHECK (metadata IS NULL OR jsonb_typeof(metadata)='object');
