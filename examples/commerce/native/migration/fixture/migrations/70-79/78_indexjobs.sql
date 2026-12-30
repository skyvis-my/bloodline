
CREATE TABLE market.indexjobs_indexes (
    tenant      text        NOT NULL,
    name        text        NOT NULL,
    provider    text        NOT NULL DEFAULT 'postgres',
    generation  bigint      NOT NULL DEFAULT 1 CHECK (generation >= 1),
    built_at    timestamptz NOT NULL DEFAULT now(),
    synced_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant, name),
    CHECK (btrim(tenant) <> '' AND btrim(name) <> '')
);

CREATE TABLE market.indexjobs_documents (
    tenant       text        NOT NULL,
    name         text        NOT NULL,
    document_id  text        NOT NULL,
    payload      jsonb       NOT NULL CHECK (jsonb_typeof(payload) = 'object'),
    revision     bigint      NOT NULL CHECK (revision >= 1),
    generation   bigint      NOT NULL CHECK (generation >= 1),
    indexed_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant, name, document_id),
    FOREIGN KEY (tenant, name) REFERENCES market.indexjobs_indexes (tenant, name) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(name) <> '' AND btrim(document_id) <> '')
);

CREATE INDEX indexjobs_documents_generation_idx ON market.indexjobs_documents (tenant, name, generation);

CREATE TABLE market.indexjobs_versions (
    tenant        text        NOT NULL,
    name          text        NOT NULL,
    document_id   text        NOT NULL,
    revision      bigint      NOT NULL CHECK (revision >= 1),
    payload       jsonb       NOT NULL CHECK (jsonb_typeof(payload) = 'object'),
    superseded_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant, name, document_id, revision),
    FOREIGN KEY (tenant, name) REFERENCES market.indexjobs_indexes (tenant, name) ON DELETE CASCADE
);

CREATE TABLE market.indexjobs_jobs (
    tenant     text        NOT NULL,
    id         text        NOT NULL,
    name       text        NOT NULL,
    strategy   text        NOT NULL CHECK (strategy IN ('swap','in_place')),
    since      timestamptz,
    filters    jsonb       NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(filters) = 'object'),
    added      bigint      NOT NULL DEFAULT 0 CHECK (added >= 0),
    revised    bigint      NOT NULL DEFAULT 0 CHECK (revised >= 0),
    removed    bigint      NOT NULL DEFAULT 0 CHECK (removed >= 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant, id),
    FOREIGN KEY (tenant, name) REFERENCES market.indexjobs_indexes (tenant, name) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '')
);

CREATE TABLE market.indexjobs_changes (
    tenant      text        NOT NULL,
    document_id text        NOT NULL,
    kind        text        NOT NULL CHECK (kind IN ('insert','update','delete')),
    changed_at  timestamptz NOT NULL DEFAULT now(),
    applied_at  timestamptz,
    PRIMARY KEY (tenant, document_id),
    CHECK (btrim(tenant) <> '' AND btrim(document_id) <> ''),
    CHECK (applied_at IS NULL OR applied_at >= changed_at)
);

CREATE FUNCTION market.indexjobs_note() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        INSERT INTO market.indexjobs_changes (tenant,document_id,kind)
            VALUES (OLD.tenant,OLD.id,'delete')
            ON CONFLICT (tenant,document_id) DO UPDATE
                SET kind='delete', changed_at=now(), applied_at=NULL;
        RETURN OLD;
    END IF;
    INSERT INTO market.indexjobs_changes (tenant,document_id,kind)
        VALUES (NEW.tenant,NEW.id,CASE WHEN TG_OP = 'INSERT' THEN 'insert' ELSE 'update' END)
        ON CONFLICT (tenant,document_id) DO UPDATE
            SET kind=EXCLUDED.kind, changed_at=now(), applied_at=NULL;
    RETURN NEW;
END $$;

CREATE TRIGGER indexjobs_products AFTER INSERT OR UPDATE OR DELETE ON market.products
FOR EACH ROW EXECUTE FUNCTION market.indexjobs_note();

CREATE FUNCTION market.indexjobs_seed(p market.products) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('id',p.id,'title',p.title,'unit_price',p.unit_price,'stock',p.stock)
$$;

CREATE FUNCTION market.indexjobs_like(fields jsonb, wanted text, value text) RETURNS boolean
LANGUAGE sql STABLE AS $$
    SELECT CASE
        WHEN fields IS NULL OR fields->wanted IS NULL THEN true
        WHEN jsonb_typeof(fields->wanted) = 'array' THEN EXISTS (
            SELECT 1 FROM jsonb_array_elements(fields->wanted) AS v(x) WHERE coalesce(v.x #>> '{}','') = value)
        ELSE coalesce(fields->wanted #>> '{}','') = value
    END
$$;

CREATE FUNCTION market.indexjobs_scope(t text, idx text, whole boolean, since_time timestamptz,
                                       fields jsonb, doc text)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (
               SELECT 1 FROM market.products p
               WHERE p.tenant = t AND p.id = doc
                 AND market.indexjobs_like(fields,'id',p.id)
                 AND market.indexjobs_like(fields,'title',p.title)
                 AND market.indexjobs_like(fields,'unit_price',p.unit_price::text)
                 AND market.indexjobs_like(fields,'stock',p.stock::text))
       AND (whole
            OR (since_time IS NULL AND EXISTS (SELECT 1 FROM market.indexjobs_changes c
                   WHERE c.tenant = t AND c.document_id = doc AND c.applied_at IS NULL))
            OR (since_time IS NOT NULL AND EXISTS (SELECT 1 FROM market.indexjobs_changes c
                   WHERE c.tenant = t AND c.document_id = doc AND c.changed_at >= since_time)))
$$;

CREATE FUNCTION market.indexjobs_reconcile(t text, idx text, whole boolean, since_time timestamptz,
                                           fields jsonb, swap boolean)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    gen bigint;
    onward bigint;
    gone integer := 0;
    stale integer := 0;
    fresh integer := 0;
    work jsonb;
BEGIN
    SELECT i.generation INTO STRICT gen FROM market.indexjobs_indexes i WHERE i.tenant = t AND i.name = idx;
    onward := CASE WHEN swap THEN gen + 1 ELSE gen END;

    INSERT INTO market.indexjobs_versions (tenant,name,document_id,revision,payload)
    SELECT d.tenant,d.name,d.document_id,d.revision,d.payload
    FROM market.indexjobs_documents d
    WHERE d.tenant = t AND d.name = idx
      AND NOT EXISTS (SELECT 1 FROM market.products p WHERE p.tenant = t AND p.id = d.document_id);
    GET DIAGNOSTICS gone = ROW_COUNT;
    DELETE FROM market.indexjobs_documents d
    WHERE d.tenant = t AND d.name = idx
      AND NOT EXISTS (SELECT 1 FROM market.products p WHERE p.tenant = t AND p.id = d.document_id);

    INSERT INTO market.indexjobs_versions (tenant,name,document_id,revision,payload)
    SELECT d.tenant,d.name,d.document_id,d.revision,d.payload
    FROM market.indexjobs_documents d JOIN market.products p ON p.tenant = d.tenant AND p.id = d.document_id
    WHERE d.tenant = t AND d.name = idx
      AND market.indexjobs_scope(t,idx,whole,since_time,fields,d.document_id)
      AND d.payload IS DISTINCT FROM market.indexjobs_seed(p);
    GET DIAGNOSTICS stale = ROW_COUNT;

    UPDATE market.indexjobs_documents d
    SET payload = market.indexjobs_seed(p), revision = d.revision + 1, generation = onward, indexed_at = now()
    FROM market.products p
    WHERE d.tenant = t AND d.name = idx AND p.tenant = t AND p.id = d.document_id
      AND market.indexjobs_scope(t,idx,whole,since_time,fields,d.document_id)
      AND d.payload IS DISTINCT FROM market.indexjobs_seed(p);

    INSERT INTO market.indexjobs_documents (tenant,name,document_id,payload,revision,generation)
    SELECT t,idx,p.id,market.indexjobs_seed(p),
           (SELECT coalesce(max(v.revision),0) + 1 FROM market.indexjobs_versions v
             WHERE v.tenant = t AND v.name = idx AND v.document_id = p.id),
           onward
    FROM market.products p
    WHERE p.tenant = t AND market.indexjobs_scope(t,idx,whole,since_time,fields,p.id)
      AND NOT EXISTS (SELECT 1 FROM market.indexjobs_documents d
                       WHERE d.tenant = t AND d.name = idx AND d.document_id = p.id)
    ON CONFLICT (tenant,name,document_id) DO NOTHING;
    GET DIAGNOSTICS fresh = ROW_COUNT;

    IF swap THEN
        UPDATE market.indexjobs_documents d SET generation = onward
        WHERE d.tenant = t AND d.name = idx AND d.generation <> onward;
        UPDATE market.indexjobs_indexes i SET generation = onward WHERE i.tenant = t AND i.name = idx;
    END IF;

    UPDATE market.indexjobs_indexes i SET synced_at = now() WHERE i.tenant = t AND i.name = idx;

    UPDATE market.indexjobs_changes c SET applied_at = now()
    FROM market.products p
    WHERE c.tenant = t AND c.tenant = p.tenant AND c.document_id = p.id
      AND c.applied_at IS NULL AND c.kind <> 'delete' AND EXISTS (
        SELECT 1 FROM market.indexjobs_documents d
        WHERE d.tenant = t AND d.name = idx AND d.document_id = c.document_id
          AND (d.indexed_at >= c.changed_at OR d.payload = market.indexjobs_seed(p)));
    DELETE FROM market.indexjobs_changes c
    WHERE c.tenant = t AND c.kind = 'delete' AND NOT EXISTS (
        SELECT 1 FROM market.indexjobs_documents d
        WHERE d.tenant = t AND d.name = idx AND d.document_id = c.document_id);

    work := jsonb_build_object('added',fresh,'revised',stale,'removed',gone);
    RETURN work;
END $$;

CREATE FUNCTION market.indexjobs_reindex(t text, idx text, job text, body text) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    doc jsonb;
    method text;
    since_time timestamptz;
    fields jsonb;
    wanted text;
    held jsonb;
    work jsonb;
BEGIN
    BEGIN
        doc := COALESCE(NULLIF(btrim(body),'')::jsonb,'{}'::jsonb);
    EXCEPTION WHEN data_exception THEN
        RETURN 'invalid';
    END;
    IF jsonb_typeof(doc) <> 'object' THEN RETURN 'invalid'; END IF;
    IF doc - ARRAY['since','filters','strategy'] <> '{}'::jsonb THEN RETURN 'invalid'; END IF;
    method := 'swap';
    IF doc ? 'strategy' THEN
        IF jsonb_typeof(doc->'strategy') <> 'string' THEN RETURN 'invalid'; END IF;
        method := doc->>'strategy';
        IF method NOT IN ('swap','in_place') THEN RETURN 'invalid'; END IF;
    END IF;
    since_time := NULL;
    IF doc ? 'since' THEN
        IF jsonb_typeof(doc->'since') <> 'string'
           OR doc->>'since' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}(:[0-9]{2})?(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$'
        THEN RETURN 'invalid'; END IF;
        BEGIN
            since_time := (doc->>'since')::timestamptz;
        EXCEPTION WHEN data_exception THEN
            RETURN 'invalid';
        END;
    END IF;
    fields := NULL;
    IF doc ? 'filters' THEN
        fields := doc->'filters';
        IF jsonb_typeof(fields) <> 'object' THEN RETURN 'invalid'; END IF;
        FOR wanted, held IN SELECT key, value FROM jsonb_each(fields) LOOP
            IF wanted NOT IN ('id','title','unit_price','stock') THEN RETURN 'invalid'; END IF;
            IF jsonb_typeof(held) = 'array' THEN
                IF EXISTS (SELECT 1 FROM jsonb_array_elements(held) AS v(x)
                           WHERE jsonb_typeof(v.x) NOT IN ('string','number')) THEN RETURN 'invalid'; END IF;
            ELSIF jsonb_typeof(held) NOT IN ('string','number') THEN
                RETURN 'invalid';
            END IF;
        END LOOP;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM market.indexjobs_indexes i WHERE i.tenant = t AND i.name = idx) THEN
        RETURN 'missing';
    END IF;

    work := market.indexjobs_reconcile(t,idx,since_time IS NULL,since_time,fields,method = 'swap');
    INSERT INTO market.indexjobs_jobs (tenant,id,name,strategy,since,filters,added,revised,removed)
    VALUES (t,job,idx,method,since_time,COALESCE(fields,'{}'::jsonb),
            (work->>'added')::bigint,(work->>'revised')::bigint,(work->>'removed')::bigint);
    RETURN 'ok';
END $$;

CREATE FUNCTION market.indexjobs_sync(t text, body text) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    doc jsonb;
    move text := 'full';
    made integer := 0;
BEGIN
    BEGIN
        doc := NULLIF(btrim(body),'')::jsonb;
    EXCEPTION WHEN data_exception THEN
        RETURN 'invalid';
    END;
    IF doc IS NOT NULL AND jsonb_typeof(doc) <> 'object' THEN RETURN 'invalid'; END IF;
    IF doc ? 'strategy' THEN
        IF jsonb_typeof(doc->'strategy') <> 'string' THEN RETURN 'invalid'; END IF;
        move := doc->>'strategy';
    END IF;
    IF move NOT IN ('full','reset') THEN RETURN 'invalid'; END IF;

    INSERT INTO market.indexjobs_indexes (tenant,name) VALUES (t,'products')
        ON CONFLICT (tenant,name) DO NOTHING;
    GET DIAGNOSTICS made = ROW_COUNT;

    IF move = 'reset' THEN
        INSERT INTO market.indexjobs_versions (tenant,name,document_id,revision,payload)
        SELECT d.tenant,d.name,d.document_id,d.revision,d.payload
        FROM market.indexjobs_documents d WHERE d.tenant = t AND d.name = 'products';
        DELETE FROM market.indexjobs_documents d WHERE d.tenant = t AND d.name = 'products';
        UPDATE market.indexjobs_indexes i SET generation = i.generation + 1
        WHERE i.tenant = t AND i.name = 'products';
        PERFORM market.indexjobs_reconcile(t,'products',true,NULL,NULL::jsonb,false);
    ELSIF made = 1 THEN
        PERFORM market.indexjobs_reconcile(t,'products',true,NULL,NULL::jsonb,false);
    ELSE
        PERFORM market.indexjobs_reconcile(t,'products',false,NULL,NULL::jsonb,false);
    END IF;
    RETURN 'ok';
END $$;

CREATE FUNCTION market.indexjobs_drop(t text, idx text) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    carried bigint := 0;
    history bigint := 0;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM market.indexjobs_indexes i WHERE i.tenant = t AND i.name = idx) THEN
        RETURN 'missing';
    END IF;
    SELECT count(*) INTO carried FROM market.indexjobs_documents d WHERE d.tenant = t AND d.name = idx;
    SELECT count(*) INTO history FROM market.indexjobs_versions v WHERE v.tenant = t AND v.name = idx;
    DELETE FROM market.indexjobs_indexes i WHERE i.tenant = t AND i.name = idx;
    RETURN (jsonb_build_object('id',idx,'object','search_index','deleted',true,
        'deleted_versions',carried + history))::text;
END $$;
