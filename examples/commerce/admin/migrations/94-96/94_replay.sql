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
