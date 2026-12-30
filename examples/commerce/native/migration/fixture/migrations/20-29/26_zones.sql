
SET search_path = market, pg_catalog;

CREATE TABLE market.zones (
    tenant   text   NOT NULL,
    id       text   NOT NULL,
    name     text   NOT NULL,
    country  text   NOT NULL,
    currency text   NOT NULL,
    rate     bigint NOT NULL,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, country, currency),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> ''),
    CHECK (length(id) BETWEEN 1 AND 64 AND length(name) BETWEEN 1 AND 512),
    CHECK (country COLLATE "C" ~ '^[a-z]{2}$' AND currency COLLATE "C" ~ '^[a-z]{3}$'),
    CHECK (rate BETWEEN 0 AND 10000)
);
