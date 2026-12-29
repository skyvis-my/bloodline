
SET search_path = market, pg_catalog;

CREATE TABLE market.stock_levels (
    tenant    text   NOT NULL,
    id        text   NOT NULL,
    product   text   NOT NULL,
    location  text   NOT NULL,
    available bigint NOT NULL,
    reserved  bigint NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, product, location),
    FOREIGN KEY (tenant, product) REFERENCES market.products(tenant, id),
    FOREIGN KEY (tenant, location) REFERENCES market.locations(tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(product) BETWEEN 1 AND 64
           AND octet_length(location) BETWEEN 1 AND 64),
    CHECK (available BETWEEN 0 AND 1000000000 AND reserved BETWEEN 0 AND 1000000000)
);

CREATE INDEX stock_levels_location_idx ON market.stock_levels (tenant, location);
