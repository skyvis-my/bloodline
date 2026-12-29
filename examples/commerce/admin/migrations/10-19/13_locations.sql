
SET search_path = market, pg_catalog;

CREATE TABLE market.locations (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    name       text    NOT NULL,
    country    text    NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(name) BETWEEN 1 AND 512),
    CHECK (country COLLATE "C" ~ '^[a-z]{2}$')
);
