BEGIN;

CREATE SCHEMA critical;

CREATE TABLE critical.commands (
    tenant text NOT NULL,
    subject text NOT NULL,
    operation text NOT NULL,
    request_key text NOT NULL,
    resource text NOT NULL,
    expected bigint NOT NULL,
    semantic bytea NOT NULL,
    semantic_version smallint NOT NULL DEFAULT 0,
    command_id bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
    recorded_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant, subject, operation, request_key),
    UNIQUE (tenant, command_id)
);

CREATE VIEW critical.command_history AS
SELECT tenant, subject, operation, request_key, resource, expected, semantic, semantic_version
FROM critical.commands;

-- critical:replay:begin generated from schema/critical_replay.sql
CREATE TABLE critical.responses (
    tenant text NOT NULL,
    subject text NOT NULL,
    operation text NOT NULL,
    request_key text NOT NULL,
    status smallint NOT NULL,
    body text NOT NULL,
    resource text NOT NULL,
    retention_seconds bigint NOT NULL,
    recorded_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant, subject, operation, request_key),
    FOREIGN KEY (tenant, subject, operation, request_key)
        REFERENCES critical.commands (tenant, subject, operation, request_key) ON DELETE CASCADE,
    CHECK (status IN (200, 201, 202, 204)),
    CHECK ((status = 204) = (body = '')),
    CHECK (octet_length(body) <= 65536),
    CHECK (octet_length(resource) BETWEEN 1 AND 512),
    CHECK (retention_seconds BETWEEN 1 AND 2592000),
    CHECK (tenant COLLATE "C" ~ '^[a-zA-Z0-9._:@~-]{1,96}$'),
    CHECK (subject COLLATE "C" ~ '^[a-zA-Z0-9._:@~-]{1,150}$'),
    CHECK (request_key COLLATE "C" ~ '^[a-zA-Z0-9._-]{1,128}$')
);
-- critical:replay:end

CREATE TABLE critical.journal (
    seq bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tenant text NOT NULL,
    subject text NOT NULL,
    operation text NOT NULL,
    resource text NOT NULL,
    command_id bigint UNIQUE REFERENCES critical.commands (command_id),
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE FUNCTION critical.journal_command() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    INSERT INTO critical.journal (tenant, subject, operation, resource, command_id)
    VALUES (NEW.tenant, NEW.subject, NEW.operation, NEW.resource, NEW.command_id);
    RETURN NEW;
END $$;

CREATE TRIGGER command_evidence AFTER INSERT ON critical.commands
FOR EACH ROW EXECUTE FUNCTION critical.journal_command();

CREATE FUNCTION critical.evidence_value(field text, value jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT octet_length(value::text) <= 512 AND jsonb_typeof(value) IN ('null', CASE
        WHEN field = 'completed' THEN 'boolean'
        WHEN field IN ('stock', 'quantity', 'unit_price', 'amount') THEN 'number'
        WHEN field IN ('status', 'currency', 'email', 'locale', 'location') THEN 'string'
        ELSE 'unset' END)
$$;

CREATE TABLE critical.evidence (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tenant text NOT NULL,
    command_id bigint NOT NULL,
    field text NOT NULL,
    before_value jsonb NOT NULL,
    after_value jsonb NOT NULL,
    reason text NOT NULL,
    actor text NOT NULL,
    correlation text NOT NULL,
    recorded_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (command_id, field),
    FOREIGN KEY (tenant, command_id) REFERENCES critical.commands (tenant, command_id),
    CHECK (field IN ('status', 'completed', 'stock', 'quantity', 'unit_price', 'amount',
        'currency', 'email', 'locale', 'location')),
    CHECK (critical.evidence_value(field, before_value)),
    CHECK (critical.evidence_value(field, after_value)),
    CHECK (tenant COLLATE "C" ~ '^[A-Za-z0-9._@~:-]{1,96}$'),
    CHECK (actor COLLATE "C" ~ '^[A-Za-z0-9._@~:-]{1,150}$'),
    CHECK (correlation COLLATE "C" ~ '^[A-Za-z0-9._-]{1,128}$'),
    CHECK (reason COLLATE "C" ~ '^[a-z0-9_]{1,64}$')
);

CREATE INDEX evidence_command ON critical.evidence (tenant, command_id);

CREATE FUNCTION critical.unique_fields(doc json) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
BEGIN
    IF json_typeof(doc) = 'object' THEN
        RETURN (SELECT count(*) = count(DISTINCT key)
                    AND coalesce(bool_and(critical.unique_fields(value)), true)
                FROM json_each(doc));
    ELSIF json_typeof(doc) = 'array' THEN
        RETURN (SELECT coalesce(bool_and(critical.unique_fields(value)), true)
                FROM json_array_elements(doc));
    END IF;
    RETURN true;
END $$;

CREATE FUNCTION critical.fingerprint(payload text, revision integer) RETURNS bytea
LANGUAGE plpgsql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
BEGIN
    IF revision = 0 OR payload = '' THEN
        RETURN sha256(convert_to(payload, 'UTF8'));
    END IF;
    IF revision = 1 AND json_typeof(payload::json) = 'object'
        AND critical.unique_fields(payload::json) THEN
        RETURN sha256(convert_to(payload::jsonb::text, 'UTF8'));
    END IF;
    RETURN NULL;
EXCEPTION WHEN data_exception THEN
    RETURN NULL;
END $$;

REVOKE EXECUTE ON FUNCTION critical.evidence_value(text, jsonb),
    critical.unique_fields(json), critical.fingerprint(text, integer),
    critical.journal_command() FROM PUBLIC;

GRANT USAGE ON SCHEMA critical TO shop;
GRANT EXECUTE ON FUNCTION critical.evidence_value(text, jsonb),
    critical.unique_fields(json), critical.fingerprint(text, integer) TO shop;
GRANT SELECT ON critical.command_history TO shop;
GRANT SELECT, INSERT ON critical.commands, critical.responses TO shop;
GRANT INSERT ON critical.journal, critical.evidence TO shop;

COMMIT;
