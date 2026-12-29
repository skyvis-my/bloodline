
SET search_path = market, pg_catalog;

CREATE TABLE market.groups (
    tenant text NOT NULL,
    id     text NOT NULL,
    name   text NOT NULL,
    metadata jsonb NOT NULL DEFAULT '{}',
    UNIQUE (tenant,name),
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> ''),
    CHECK (btrim(name) <> '' AND length(name) <= 200)
);

CREATE TABLE market.group_members (
    tenant   text NOT NULL,
    group_id text NOT NULL,
    subject  text NOT NULL CHECK (length(subject) <= 64),
    PRIMARY KEY (tenant, group_id, subject),
    CHECK (btrim(tenant) <> '' AND btrim(group_id) <> '' AND btrim(subject) <> ''),
    FOREIGN KEY (tenant, group_id) REFERENCES market.groups(tenant, id) ON DELETE CASCADE
);

CREATE FUNCTION market.group_patch(t text, gid text, data jsonb, creating boolean)
RETURNS text LANGUAGE plpgsql AS $$
BEGIN
    IF jsonb_typeof(data)<>'object' OR data='{}' OR data-ARRAY['name','metadata']<>'{}'
        OR ((creating OR data ? 'name') AND (jsonb_typeof(data->'name') IS DISTINCT FROM 'string'
            OR length(btrim(data->>'name'))=0 OR length(data->>'name')>200))
        OR (data ? 'metadata' AND jsonb_typeof(data->'metadata')<>'object')
        THEN RETURN 'invalid'; END IF;
    IF creating THEN
        INSERT INTO market.groups(tenant,id,name,metadata)
            VALUES(t,gid,data->>'name',coalesce(data->'metadata','{}'));
    ELSE
        UPDATE market.groups SET name=coalesce(data->>'name',name),
            metadata=metadata||coalesce(data->'metadata','{}') WHERE tenant=t AND id=gid;
        IF NOT FOUND THEN RETURN 'missing'; END IF;
    END IF;
    RETURN 'ok';
EXCEPTION WHEN unique_violation THEN RETURN 'duplicate';
END $$;

CREATE FUNCTION market.group_delta(t text, gid text, data jsonb)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    additions jsonb := coalesce(data->'add','[]');
    removals jsonb := coalesce(data->'remove','[]');
    requested jsonb := additions||removals;
BEGIN
    IF jsonb_typeof(data)<>'object' OR data='{}' OR data-ARRAY['add','remove']<>'{}'
        OR jsonb_typeof(additions)<>'array' OR jsonb_typeof(removals)<>'array'
        THEN RETURN 'invalid'; END IF;
    IF jsonb_array_length(requested)>2000
        OR EXISTS (SELECT FROM jsonb_array_elements(requested) WHERE jsonb_typeof(value)<>'string')
        OR (SELECT count(DISTINCT value) FROM jsonb_array_elements_text(requested))<>jsonb_array_length(requested)
        THEN RETURN 'invalid'; END IF;
    PERFORM FROM market.groups WHERE tenant=t AND id=gid FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing_group'; END IF;
    PERFORM FROM market.customers WHERE tenant=t AND requested ? subject ORDER BY subject FOR KEY SHARE;
    IF (SELECT count(*) FROM market.customers WHERE tenant=t AND requested ? subject)<>jsonb_array_length(requested)
        THEN RETURN 'missing'; END IF;
    DELETE FROM market.group_members WHERE tenant=t AND group_id=gid AND removals ? subject;
    INSERT INTO market.group_members(tenant,group_id,subject)
        SELECT t,gid,value FROM jsonb_array_elements_text(additions) ON CONFLICT DO NOTHING;
    IF (SELECT count(*) FROM market.group_members WHERE tenant=t AND group_id=gid)>1000
        THEN RETURN 'invalid'; END IF;
    RETURN 'ok';
END $$;
