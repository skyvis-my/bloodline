
SET search_path = market, pg_catalog;

CREATE TABLE market.campaigns (
    tenant   text   NOT NULL,
    id       text   NOT NULL,
    title    text   NOT NULL,
    status   text   NOT NULL DEFAULT 'draft'
             CHECK (status IN ('draft', 'active', 'paused')),
    rate_bps bigint NOT NULL CHECK (rate_bps BETWEEN 0 AND 10000),
    cap      bigint NOT NULL DEFAULT 0 CHECK (cap >= 0),
    minimum  bigint NOT NULL DEFAULT 0 CHECK (minimum >= 0),
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(title) <> '')
);
