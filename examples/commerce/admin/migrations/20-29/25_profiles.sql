
SET search_path = market, pg_catalog;

CREATE TABLE market.shipping_profiles (
    tenant   text   NOT NULL,
    id       text   NOT NULL,
    country  text   NOT NULL,
    currency text   NOT NULL,
    fee      bigint NOT NULL,
    free_at  bigint NOT NULL,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> ''),
    CHECK (id COLLATE "C" ~ '^[a-z0-9_-]{1,64}\Z'),
    CHECK (country COLLATE "C" ~ '^[a-z]{2}\Z'),
    CHECK (currency COLLATE "C" ~ '^[a-z]{3}\Z'),
    CHECK (fee BETWEEN 0 AND 100000000),
    CHECK (free_at BETWEEN 0 AND 100000000)
);
