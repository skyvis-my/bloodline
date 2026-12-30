
SET search_path = market, pg_catalog;

CREATE TABLE market.price_rules (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    rate_bps   bigint NOT NULL CHECK (rate_bps BETWEEN 0 AND 10000),
    minimum    bigint NOT NULL DEFAULT 0 CHECK (minimum >= 0),
    cap        bigint NOT NULL DEFAULT 0 CHECK (cap >= 0),
    active     boolean NOT NULL DEFAULT true,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> ''),
    CHECK (id ~ '^[A-Za-z0-9_-]{1,32}$')
);
