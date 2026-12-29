
SET search_path = market, pg_catalog;

CREATE TABLE market.taxrates (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    name       text    NOT NULL,
    code       text    NOT NULL,
    country    text    NOT NULL,
    rate       bigint  NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> '' AND btrim(code) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(name) BETWEEN 1 AND 512
           AND octet_length(code) BETWEEN 1 AND 64),
    CHECK (code COLLATE "C" ~ '^[a-z0-9_-]+$' AND country COLLATE "C" ~ '^[a-z]{2}$'),
    CHECK (rate BETWEEN 0 AND 10000)
);
