
CREATE TABLE market.layout_configurations (
    tenant             text    NOT NULL,
    id                 text    NOT NULL,
    zone               text    NOT NULL,
    subject            text    NOT NULL DEFAULT '',
    is_system_default  boolean NOT NULL DEFAULT false,
    configuration      jsonb   NOT NULL,
    created_at         timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at         timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (id COLLATE "C" ~ '^lcfg_[0-9a-f]{32}\Z'),
    CHECK (zone COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z'),
    CHECK (btrim(tenant) <> '' AND octet_length(subject) <= 64),
    CHECK ((is_system_default AND subject = '') OR (NOT is_system_default AND subject <> '')),
    CHECK (jsonb_typeof(configuration) = 'object'
           AND jsonb_typeof(configuration -> 'widgets') = 'object')
);

CREATE UNIQUE INDEX layout_configurations_default ON market.layout_configurations (tenant, zone)
    WHERE is_system_default;
CREATE UNIQUE INDEX layout_configurations_personal ON market.layout_configurations (tenant, zone, subject)
    WHERE NOT is_system_default;

CREATE TABLE market.layout_scopes (
    tenant      text    NOT NULL,
    zone        text    NOT NULL,
    subject     text    NOT NULL,
    scope       text    NOT NULL CHECK (scope IN ('personal', 'default')),
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, zone, subject),
    CHECK (zone COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z'),
    CHECK (btrim(tenant) <> '' AND octet_length(subject) BETWEEN 1 AND 64)
);

CREATE FUNCTION market.layout_configuration(t text, actor text, target text, body jsonb)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    widget text;
    item jsonb;
    total integer;
    publishes boolean;
BEGIN
    IF jsonb_typeof(body) <> 'object' OR body - ARRAY['is_default', 'configuration']::text[] <> '{}'
       OR NOT body ? 'configuration'
       OR (body ? 'is_default' AND jsonb_typeof(body -> 'is_default') <> 'boolean')
    THEN RETURN 'invalid'; END IF;
    publishes := coalesce((body ->> 'is_default')::boolean, false);
    IF jsonb_typeof(body -> 'configuration') <> 'object'
       OR (body -> 'configuration') - ARRAY['widgets']::text[] <> '{}'
       OR NOT body -> 'configuration' ? 'widgets'
       OR jsonb_typeof(body -> 'configuration' -> 'widgets') <> 'object'
    THEN RETURN 'invalid'; END IF;
    SELECT count(*) INTO total FROM jsonb_object_keys(body -> 'configuration' -> 'widgets') AS k(key);
    IF total > 64 THEN RETURN 'invalid'; END IF;
    FOR widget, item IN SELECT key, value FROM jsonb_each(body -> 'configuration' -> 'widgets') LOOP
        IF octet_length(widget) NOT BETWEEN 1 AND 64
           OR widget COLLATE "C" !~ '^[a-z0-9][a-z0-9_.-]{0,63}\Z'
           OR jsonb_typeof(item) <> 'object' OR item - ARRAY['hidden', 'section', 'order'] <> '{}'
           OR (item ? 'hidden' AND jsonb_typeof(item -> 'hidden') <> 'boolean')
           OR (item ? 'section' AND (jsonb_typeof(item -> 'section') <> 'string'
                OR octet_length(item ->> 'section') NOT BETWEEN 1 AND 64))
           OR (item ? 'order' AND jsonb_typeof(item -> 'order') <> 'number')
           OR (item ? 'order' AND (item ->> 'order') !~ '^-?[0-9]{1,6}\Z')
        THEN RETURN 'invalid'; END IF;
    END LOOP;
    IF publishes THEN
        INSERT INTO market.layout_configurations (tenant, id, zone, subject, is_system_default, configuration)
        VALUES (t, 'lcfg_' || replace(gen_random_uuid()::text, '-', ''), target, '', true,
            body -> 'configuration')
        ON CONFLICT (tenant, zone) WHERE is_system_default
        DO UPDATE SET configuration = EXCLUDED.configuration, updated_at = CURRENT_TIMESTAMP;
    ELSE
        INSERT INTO market.layout_configurations (tenant, id, zone, subject, is_system_default, configuration)
        VALUES (t, 'lcfg_' || replace(gen_random_uuid()::text, '-', ''), target, actor, false,
            body -> 'configuration')
        ON CONFLICT (tenant, zone, subject) WHERE NOT is_system_default
        DO UPDATE SET configuration = EXCLUDED.configuration, updated_at = CURRENT_TIMESTAMP;
    END IF;
    INSERT INTO market.layout_scopes (tenant, zone, subject, scope)
    VALUES (t, target, actor, CASE WHEN publishes THEN 'default' ELSE 'personal' END)
    ON CONFLICT (tenant, zone, subject)
    DO UPDATE SET scope = EXCLUDED.scope, updated_at = CURRENT_TIMESTAMP;
    RETURN 'ok';
END $$;
