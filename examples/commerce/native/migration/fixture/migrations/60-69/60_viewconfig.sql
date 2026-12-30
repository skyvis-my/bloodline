
SET search_path = market, pg_catalog;

CREATE TABLE market.view_configurations (
    tenant            text        NOT NULL,
    id                text        NOT NULL,
    entity            text        NOT NULL,
    name              text,
    actor_id          text,
    is_system_default boolean     NOT NULL DEFAULT false,
    configuration     jsonb       NOT NULL,
    created_at        timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at        timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> ''),
    CHECK (id COLLATE "C" ~ '^vcfg_[0-9a-f]{32}$'),
    CHECK (entity COLLATE "C" ~ '^[a-z][a-z0-9_]{0,63}$'),
    CHECK (actor_id IS NULL OR actor_id COLLATE "C" ~ '^[a-zA-Z0-9_-]{1,64}$'),
    CHECK (is_system_default = (actor_id IS NULL)),
    CHECK (name IS NULL OR (btrim(name) <> '' AND octet_length(name) <= 256)),
    CHECK (is_system_default OR name IS NOT NULL),
    CHECK (jsonb_typeof(configuration) = 'object' AND octet_length(configuration::text) <= 4096)
);

CREATE UNIQUE INDEX view_configurations_named
    ON market.view_configurations(tenant, entity, coalesce(actor_id, ''), lower(name));

CREATE INDEX view_configurations_entity
    ON market.view_configurations(tenant, entity, created_at DESC, id DESC);

CREATE TABLE market.view_actives (
    tenant           text        NOT NULL,
    entity           text        NOT NULL,
    actor_id         text        NOT NULL,
    configuration_id text        NOT NULL,
    created_at       timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at       timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, entity, actor_id),
    CHECK (entity COLLATE "C" ~ '^[a-z][a-z0-9_]{0,63}$'),
    CHECK (actor_id COLLATE "C" ~ '^[a-zA-Z0-9_-]{1,64}$'),
    FOREIGN KEY (tenant, configuration_id) REFERENCES market.view_configurations(tenant, id) ON DELETE CASCADE
);

CREATE FUNCTION market.view_named(raw text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN raw ~ '^[a-zA-Z][a-zA-Z0-9_-]{0,63}$' THEN lower(replace(raw, '-', '_')) END
$$;

CREATE FUNCTION market.view_entity(raw text) RETURNS text
LANGUAGE sql STABLE AS $$
    SELECT c.table_name FROM information_schema.columns c
    WHERE c.table_schema = 'market' AND c.table_name = market.view_named(raw)
      AND c.column_name = 'tenant'
      AND EXISTS (SELECT FROM information_schema.columns k
                  WHERE k.table_schema = 'market' AND k.table_name = c.table_name AND k.column_name = 'id')
    LIMIT 1
$$;

CREATE FUNCTION market.view_columns(raw text) RETURNS jsonb
LANGUAGE plpgsql STABLE AS $$
DECLARE
    named text;
BEGIN
    named := market.view_entity(raw);
    IF named IS NULL THEN RETURN NULL; END IF;
    RETURN (
        SELECT COALESCE(jsonb_agg(json_build_object(
                    'key', c.column_name,
                    'name', initcap(replace(c.column_name, '_', ' ')),
                    'type', CASE
                        WHEN c.data_type IN ('smallint','integer','bigint','numeric','real','double precision') THEN 'number'
                        WHEN c.data_type IN ('date','timestamp without time zone','timestamp with time zone') THEN 'datetime'
                        WHEN c.data_type = 'boolean' THEN 'boolean'
                        WHEN c.data_type IN ('json','jsonb') THEN 'json'
                        ELSE 'string' END,
                    'required', c.is_nullable = 'NO',
                    'sortable', true,
                    'filter', CASE
                        WHEN c.data_type IN ('json','jsonb') THEN NULL
                        WHEN c.data_type = 'boolean' THEN json_build_object('type', 'boolean', 'options',
                            json_build_array(json_build_object('value', true, 'label', 'Yes'),
                                             json_build_object('value', false, 'label', 'No')))
                        WHEN c.data_type IN ('date','timestamp without time zone','timestamp with time zone') THEN json_build_object('type', 'date-range')
                        WHEN c.data_type IN ('smallint','integer','bigint','numeric','real','double precision') THEN json_build_object('type', 'number')
                        ELSE json_build_object('type', 'text') END
                ) ORDER BY (c.column_name = 'id') DESC, c.ordinal_position), '[]'::jsonb)
        FROM information_schema.columns c
        WHERE c.table_schema = 'market' AND c.table_name = named AND c.column_name <> 'tenant');
END $$;

CREATE FUNCTION market.view_entities(t text) RETURNS jsonb
LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(json_build_object(
                    'name', d.name, 'plural_name', d.name,
                    'title', initcap(replace(d.name, '_', ' ')),
                    'column_count', d.columns, 'saved', d.saved) ORDER BY d.name)
        FROM (SELECT c.table_name AS name,
                     count(*) FILTER (WHERE c.column_name <> 'tenant') AS columns,
                     (SELECT count(*) FROM market.view_configurations v
                       WHERE v.tenant = t AND v.entity = c.table_name) AS saved
              FROM information_schema.columns c
              WHERE c.table_schema = 'market'
              GROUP BY c.table_name
              HAVING count(*) FILTER (WHERE c.column_name = 'tenant') = 1
                 AND count(*) FILTER (WHERE c.column_name = 'id') = 1) d), '[]'::jsonb);
END $$;

CREATE FUNCTION market.view_record(c market.view_configurations) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT json_build_object('id', c.id, 'entity', c.entity, 'name', c.name, 'user_id', c.actor_id,
        'is_system_default', c.is_system_default, 'configuration', c.configuration,
        'created_at', c.created_at, 'updated_at', c.updated_at)
$$;

CREATE FUNCTION market.view_keys(shape text[], listed jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE
        WHEN jsonb_typeof(listed) IS DISTINCT FROM 'array' THEN false
        WHEN jsonb_array_length(listed) NOT BETWEEN 1 AND 64 THEN false
        WHEN EXISTS (SELECT FROM jsonb_array_elements(listed) a
                     WHERE jsonb_typeof(a) IS DISTINCT FROM 'string') THEN false
        WHEN (SELECT count(DISTINCT a) - count(*) FROM jsonb_array_elements_text(listed) a) <> 0 THEN false
        ELSE (SELECT count(*) FROM jsonb_array_elements_text(listed) a WHERE a <> ALL(shape)) = 0
    END
$$;

CREATE FUNCTION market.view_shape(shape text[], work jsonb) RETURNS text
LANGUAGE sql STABLE AS $$
    SELECT CASE
        WHEN jsonb_typeof(work) IS DISTINCT FROM 'object' THEN 'configuration'
        WHEN work - ARRAY['visible_columns','column_order','column_widths','filters','sorting','search'] <> '{}' THEN 'member'
        WHEN NOT market.view_keys(shape, work->'visible_columns') THEN 'visible_columns'
        WHEN NOT market.view_keys(shape, work->'column_order') THEN 'column_order'
        WHEN work ? 'column_widths' AND (jsonb_typeof(work->'column_widths') IS DISTINCT FROM 'object'
            OR (work->'column_widths') - shape <> '{}'
            OR EXISTS (SELECT FROM jsonb_each(work->'column_widths')
                       WHERE jsonb_typeof(value) IS DISTINCT FROM 'number' OR value::text !~ '^[1-9][0-9]{0,5}$'))
            THEN 'column_widths'
        WHEN work ? 'filters' AND (jsonb_typeof(work->'filters') IS DISTINCT FROM 'object'
            OR octet_length((work->'filters')::text) > 1024
            OR EXISTS (SELECT FROM jsonb_object_keys(work->'filters') k WHERE k <> ALL(shape)))
            THEN 'filters'
        WHEN work ? 'sorting' AND jsonb_typeof(work->'sorting') NOT IN ('object','null') THEN 'sorting'
        WHEN jsonb_typeof(work->'sorting') = 'object' AND (
            (work->'sorting') - ARRAY['id','desc'] <> '{}'
            OR NOT (work->'sorting') ? 'id'
            OR jsonb_typeof(work->'sorting'->'id') IS DISTINCT FROM 'string'
            OR (work->'sorting') #>> '{id}' <> ALL(shape)
            OR NOT (work->'sorting') ? 'desc'
            OR jsonb_typeof(work->'sorting'->'desc') IS DISTINCT FROM 'boolean') THEN 'sorting'
        WHEN work ? 'search' AND (jsonb_typeof(work->'search') IS DISTINCT FROM 'string'
            OR octet_length(work->>'search') > 512) THEN 'search'
        WHEN octet_length(work::text) > 4096 THEN 'configuration'
    END
$$;

CREATE FUNCTION market.view_list(t text, actor text, raw text, room bigint, skip bigint) RETURNS text
LANGUAGE plpgsql STABLE AS $$
DECLARE
    named text;
    total bigint;
    body jsonb;
BEGIN
    named := market.view_entity(raw);
    IF named IS NULL THEN RETURN 'invalid'; END IF;
    SELECT count(*) INTO total FROM market.view_configurations c
        WHERE c.tenant = t AND c.entity = named AND (c.actor_id IS NULL OR c.actor_id = actor);
    SELECT COALESCE(json_agg(market.view_record(c) ORDER BY c.created_at DESC, c.id DESC), '[]'::json)
        INTO body
    FROM market.view_configurations c
    JOIN (SELECT id FROM market.view_configurations
          WHERE tenant = t AND entity = named AND (actor_id IS NULL OR actor_id = actor)
          ORDER BY created_at DESC, id DESC LIMIT room OFFSET skip) picked USING (id)
    WHERE c.tenant = t AND c.entity = named;
    RETURN json_build_object('view_configurations', body, 'count', total, 'offset', skip,
        'limit', room)::text;
END $$;

CREATE FUNCTION market.view_show(t text, raw text, handle text) RETURNS text
LANGUAGE plpgsql STABLE AS $$
DECLARE
    named text;
    body jsonb;
BEGIN
    named := market.view_entity(raw);
    IF named IS NULL THEN RETURN 'invalid'; END IF;
    SELECT market.view_record(c) INTO body FROM market.view_configurations c
        WHERE c.tenant = t AND c.entity = named AND c.id = handle;
    IF body IS NULL THEN RETURN 'missing'; END IF;
    RETURN json_build_object('view_configuration', body)::text;
END $$;

CREATE FUNCTION market.view_active(t text, actor text, raw text) RETURNS text
LANGUAGE plpgsql STABLE AS $$
DECLARE
    named text;
    body jsonb;
    shared boolean;
    standing boolean;
BEGIN
    named := market.view_entity(raw);
    IF named IS NULL THEN RETURN 'invalid'; END IF;
    SELECT EXISTS (SELECT FROM market.view_configurations c
                   WHERE c.tenant = t AND c.entity = named AND c.actor_id IS NULL) INTO standing;
    SELECT market.view_record(c), c.is_system_default INTO body, shared
    FROM market.view_actives a
    JOIN market.view_configurations c ON c.tenant = a.tenant AND c.entity = a.entity AND c.id = a.configuration_id
    WHERE a.tenant = t AND a.entity = named AND a.actor_id = actor;
    IF body IS NULL THEN
        SELECT market.view_record(c) INTO body FROM market.view_configurations c
            WHERE c.tenant = t AND c.entity = named AND c.actor_id IS NULL
            ORDER BY c.created_at DESC, c.id DESC LIMIT 1;
        IF body IS NULL THEN
            RETURN json_build_object('view_configuration', NULL, 'is_default_active', true,
                'default_type', 'code')::text;
        END IF;
        shared := true;
    END IF;
    RETURN json_build_object('view_configuration', body, 'is_default_active', shared,
        'default_type', CASE WHEN standing THEN 'system' ELSE 'code' END)::text;
END $$;

CREATE FUNCTION market.view_configuration_save(
    t text, actor text, raw text, handle text, mode text, data jsonb)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    named text;
    shape text[];
    held market.view_configurations%ROWTYPE;
    work jsonb;
    shared boolean;
    label text;
BEGIN
    IF jsonb_typeof(data) IS DISTINCT FROM 'object' OR mode NOT IN ('create','update') THEN RETURN 'invalid'; END IF;
    named := market.view_entity(raw);
    IF named IS NULL THEN RETURN 'invalid'; END IF;
    IF data - ARRAY['name','is_system_default','set_active','configuration'] <> '{}' THEN RETURN 'invalid'; END IF;
    IF data ? 'name' AND (jsonb_typeof(data->'name') IS DISTINCT FROM 'string'
        OR btrim(data->>'name') = '' OR octet_length(data->>'name') > 256) THEN RETURN 'invalid'; END IF;
    IF data ? 'is_system_default' AND jsonb_typeof(data->'is_system_default') IS DISTINCT FROM 'boolean'
    THEN RETURN 'invalid'; END IF;
    IF data ? 'set_active' AND jsonb_typeof(data->'set_active') IS DISTINCT FROM 'boolean'
    THEN RETURN 'invalid'; END IF;
    IF data ? 'configuration' AND jsonb_typeof(data->'configuration') IS DISTINCT FROM 'object'
    THEN RETURN 'invalid'; END IF;

    IF mode = 'create' THEN
        IF NOT data ? 'configuration' THEN RETURN 'invalid'; END IF;
        work := data->'configuration';
        shared := coalesce((data->>'is_system_default')::boolean, false);
        label := NULLIF(btrim(coalesce(data->>'name', '')), '');
    ELSE
        SELECT * INTO held FROM market.view_configurations
            WHERE tenant = t AND id = handle AND entity = named FOR UPDATE;
        IF NOT FOUND THEN RETURN 'missing'; END IF;
        IF held.actor_id IS NOT NULL AND held.actor_id <> actor THEN RETURN 'denied'; END IF;
        work := held.configuration;
        IF data ? 'configuration' THEN work := work || (data->'configuration'); END IF;
        shared := coalesce((data->>'is_system_default')::boolean, held.is_system_default);
        label := coalesce(NULLIF(btrim(coalesce(data->>'name', '')), ''), held.name);
    END IF;
    IF NOT shared AND label IS NULL THEN RETURN 'invalid'; END IF;

    shape := coalesce((SELECT array_agg(k->>'key') FROM jsonb_array_elements(market.view_columns(raw)) k),
        '{}'::text[]);
    IF market.view_shape(shape, work) IS NOT NULL THEN RETURN 'invalid'; END IF;

    IF mode = 'create' THEN
        BEGIN
            INSERT INTO market.view_configurations(tenant, id, entity, actor_id, name,
                is_system_default, configuration)
            VALUES (t, handle, named, CASE WHEN shared THEN NULL ELSE actor END, label, shared, work);
        EXCEPTION WHEN unique_violation THEN
            RETURN 'conflict';
        END;
    ELSE
        UPDATE market.view_configurations
            SET name = label, is_system_default = shared,
                actor_id = CASE WHEN shared THEN NULL ELSE coalesce(held.actor_id, actor) END,
                configuration = work, updated_at = CURRENT_TIMESTAMP
            WHERE tenant = t AND id = handle;
    END IF;

    IF coalesce((data->>'set_active')::boolean, false) THEN
        INSERT INTO market.view_actives(tenant, entity, actor_id, configuration_id)
        VALUES (t, named, actor, handle)
        ON CONFLICT (tenant, entity, actor_id) DO UPDATE
            SET configuration_id = EXCLUDED.configuration_id, updated_at = CURRENT_TIMESTAMP;
    END IF;
    RETURN 'ok';
END $$;

CREATE FUNCTION market.view_configuration_drop(t text, actor text, raw text, handle text) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    named text;
    holder text;
BEGIN
    named := market.view_entity(raw);
    IF named IS NULL THEN RETURN 'invalid'; END IF;
    SELECT actor_id INTO holder FROM market.view_configurations
        WHERE tenant = t AND id = handle AND entity = named FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing'; END IF;
    IF holder IS NOT NULL AND holder <> actor THEN RETURN 'denied'; END IF;
    DELETE FROM market.view_configurations WHERE tenant = t AND id = handle;
    RETURN 'ok';
END $$;

CREATE FUNCTION market.view_active_apply(t text, actor text, raw text, data jsonb) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    named text;
    picked text;
BEGIN
    IF jsonb_typeof(data) IS DISTINCT FROM 'object'
       OR NOT data ? 'view_configuration_id' OR data - 'view_configuration_id' <> '{}'
    THEN RETURN 'invalid'; END IF;
    named := market.view_entity(raw);
    IF named IS NULL THEN RETURN 'invalid'; END IF;
    IF jsonb_typeof(data->'view_configuration_id') = 'null' THEN
        DELETE FROM market.view_actives WHERE tenant = t AND entity = named AND actor_id = actor;
        RETURN 'ok';
    END IF;
    IF jsonb_typeof(data->'view_configuration_id') IS DISTINCT FROM 'string'
       OR octet_length(data->>'view_configuration_id') > 64 THEN RETURN 'invalid'; END IF;
    picked := data->>'view_configuration_id';
    IF NOT EXISTS (SELECT FROM market.view_configurations c
                   WHERE c.tenant = t AND c.id = picked AND c.entity = named) THEN RETURN 'missing'; END IF;
    IF EXISTS (SELECT FROM market.view_configurations c WHERE c.tenant = t AND c.id = picked
               AND c.actor_id IS NOT NULL AND c.actor_id <> actor) THEN RETURN 'denied'; END IF;
    INSERT INTO market.view_actives(tenant, entity, actor_id, configuration_id)
    VALUES (t, named, actor, picked)
    ON CONFLICT (tenant, entity, actor_id) DO UPDATE
        SET configuration_id = EXCLUDED.configuration_id, updated_at = CURRENT_TIMESTAMP;
    RETURN 'ok';
END $$;
