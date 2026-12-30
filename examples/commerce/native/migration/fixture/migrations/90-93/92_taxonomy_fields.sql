ALTER TABLE market.taxonomy ADD COLUMN external_id text,
    ADD COLUMN updated_at timestamptz;
UPDATE market.taxonomy SET updated_at = created_at;
ALTER TABLE market.taxonomy ALTER COLUMN updated_at SET DEFAULT CURRENT_TIMESTAMP,
    ALTER COLUMN updated_at SET NOT NULL;
CREATE FUNCTION market.taxonomy_touch() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    NEW.updated_at := CURRENT_TIMESTAMP;
    RETURN NEW;
END $$;
CREATE TRIGGER taxonomy_touch BEFORE UPDATE ON market.taxonomy
    FOR EACH ROW EXECUTE FUNCTION market.taxonomy_touch();
CREATE INDEX taxonomy_external ON market.taxonomy(tenant,kind,external_id) WHERE external_id IS NOT NULL;
