CREATE SCHEMA IF NOT EXISTS hp;

CREATE TABLE hp.projects (
    tenant   text    NOT NULL,
    id       text    NOT NULL,
    version  bigint  NOT NULL DEFAULT 1 CHECK (version >= 1),
    archived boolean NOT NULL DEFAULT false,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '')
);

CREATE TABLE hp.receipts (
    tenant      text   NOT NULL,
    subject     text   NOT NULL,
    operation   text   NOT NULL,
    request_key text   NOT NULL,
    resource    text   NOT NULL,
    expected    bigint NOT NULL CHECK (expected >= 1),
    recorded_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, subject, operation, request_key),
    CHECK (btrim(tenant) <> '' AND btrim(subject) <> '' AND btrim(operation) <> ''
        AND btrim(resource) <> '' AND length(request_key) BETWEEN 1 AND 128)
);

CREATE TABLE hp.audit (
    tenant      text   NOT NULL,
    subject     text   NOT NULL,
    operation   text   NOT NULL,
    request_key text   NOT NULL,
    resource    text   NOT NULL,
    expected    bigint NOT NULL CHECK (expected >= 1),
    recorded_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, subject, operation, request_key),
    CHECK (btrim(tenant) <> '' AND btrim(subject) <> '' AND btrim(operation) <> ''
        AND btrim(resource) <> '' AND length(request_key) BETWEEN 1 AND 128)
);

CREATE TABLE hp.outbox (
    tenant      text    NOT NULL,
    subject     text    NOT NULL,
    operation   text    NOT NULL,
    request_key text    NOT NULL,
    resource    text    NOT NULL,
    expected    bigint  NOT NULL CHECK (expected >= 1),
    delivered   boolean NOT NULL DEFAULT false,
    recorded_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, subject, operation, request_key),
    CHECK (btrim(tenant) <> '' AND btrim(subject) <> '' AND btrim(operation) <> ''
        AND btrim(resource) <> '' AND length(request_key) BETWEEN 1 AND 128)
);

CREATE INDEX outbox_pending ON hp.outbox (tenant, request_key) WHERE NOT delivered;
