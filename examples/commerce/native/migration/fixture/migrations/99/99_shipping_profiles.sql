
SET search_path = market, pg_catalog;

-- Medusa v2.25.6 shipping profiles carry a name, a free-form type and nullable
-- metadata. The original table priced a destination, so those members stay
-- beside the profile members as nullable columns.
ALTER TABLE market.shipping_profiles ADD COLUMN name text,
    ADD COLUMN type text,
    ADD COLUMN metadata jsonb,
    ADD COLUMN created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    ADD COLUMN updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    ADD COLUMN deleted_at timestamp with time zone;
ALTER TABLE market.shipping_profiles ALTER COLUMN country DROP NOT NULL,
    ALTER COLUMN currency DROP NOT NULL,
    ALTER COLUMN fee DROP NOT NULL,
    ALTER COLUMN free_at DROP NOT NULL;
ALTER TABLE market.shipping_profiles ADD CONSTRAINT profile_name_shape CHECK (
    name IS NULL OR (btrim(name) <> '' AND octet_length(name) BETWEEN 1 AND 256));
ALTER TABLE market.shipping_profiles ADD CONSTRAINT profile_type_shape CHECK (
    type IS NULL OR (btrim(type) <> '' AND octet_length(type) BETWEEN 1 AND 64));
ALTER TABLE market.shipping_profiles ADD CONSTRAINT profile_metadata_shape CHECK (
    metadata IS NULL OR jsonb_typeof(metadata) = 'object');
CREATE UNIQUE INDEX shipping_profile_name ON market.shipping_profiles(tenant,name)
    WHERE deleted_at IS NULL AND name IS NOT NULL;

-- The profile name is unique among live profiles and the body is strict, so the
-- rewrite reads every member at once and reports which rule it met.
CREATE FUNCTION market.shipping_profile_patch(t text, pid text, data jsonb, creating boolean)
RETURNS text LANGUAGE plpgsql AS $$
BEGIN
    IF data IS NULL OR jsonb_typeof(data)<>'object' OR data-ARRAY['name','type','metadata']<>'{}'
        OR (NOT creating AND data='{}')
        OR (creating AND (jsonb_typeof(data->'name') IS DISTINCT FROM 'string'
            OR jsonb_typeof(data->'type') IS DISTINCT FROM 'string'))
        OR (data ? 'name' AND (jsonb_typeof(data->'name')<>'string'
            OR length(btrim(data->>'name'))=0 OR octet_length(data->>'name')>256))
        OR (data ? 'type' AND (jsonb_typeof(data->'type')<>'string'
            OR length(btrim(data->>'type'))=0 OR octet_length(data->>'type')>64))
        OR (data ? 'metadata' AND jsonb_typeof(data->'metadata') NOT IN ('object','null'))
        THEN RETURN 'invalid'; END IF;
    IF creating THEN
        INSERT INTO market.shipping_profiles(tenant,id,name,type,metadata)
            VALUES(t,pid,data->>'name',data->>'type',nullif(data->'metadata','null'::jsonb));
    ELSE
        UPDATE market.shipping_profiles SET
            name=CASE WHEN data?'name' THEN data->>'name' ELSE name END,
            type=CASE WHEN data?'type' THEN data->>'type' ELSE type END,
            metadata=CASE WHEN data?'metadata' THEN nullif(data->'metadata','null'::jsonb)
                ELSE metadata END,
            updated_at=CURRENT_TIMESTAMP
        WHERE tenant=t AND id=pid AND deleted_at IS NULL;
        IF NOT FOUND THEN RETURN 'missing'; END IF;
    END IF;
    RETURN 'ok';
EXCEPTION WHEN unique_violation THEN RETURN 'duplicate';
END $$;
