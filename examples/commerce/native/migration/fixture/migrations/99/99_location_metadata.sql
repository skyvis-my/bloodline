ALTER TABLE market.locations ADD COLUMN metadata jsonb
    CHECK (metadata IS NULL OR jsonb_typeof(metadata)='object');
