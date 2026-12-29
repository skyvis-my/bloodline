CREATE SCHEMA critical;

CREATE TABLE critical.receipts (
    tenant text NOT NULL,
    subject text NOT NULL,
    operation text NOT NULL,
    request_key text NOT NULL,
    resource text NOT NULL,
    expected bigint NOT NULL CHECK (expected > 0),
    semantic bytea NOT NULL,
    semantic_version smallint NOT NULL CHECK (semantic_version = 1),
    PRIMARY KEY (tenant, subject, operation, request_key)
);

-- This application only looks up metadata for bodyless commands.
CREATE FUNCTION critical.fingerprint(payload text, revision integer) RETURNS bytea
LANGUAGE sql IMMUTABLE STRICT AS $$
    SELECT CASE WHEN payload = '' AND revision = 1
        THEN pg_catalog.sha256(pg_catalog.convert_to(payload, 'UTF8')) END
$$;

CREATE VIEW critical.command_history AS
SELECT tenant, subject, operation, request_key, resource, expected, semantic, semantic_version
FROM critical.receipts;

INSERT INTO critical.receipts
    (tenant, subject, operation, request_key, resource, expected, semantic, semantic_version)
VALUES
    ('example', 'member', 'project-state', 'archive-7', '/projects/7/state', 1, critical.fingerprint('', 1), 1),
    ('other', 'member', 'project-state', 'private-7', '/projects/7/state', 1, critical.fingerprint('', 1), 1);
