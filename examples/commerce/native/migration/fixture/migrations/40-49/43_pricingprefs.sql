
SET search_path = market, pg_catalog;

CREATE TABLE market.price_preferences (
    tenant        text    NOT NULL,
    id            text    NOT NULL,
    name          text    NOT NULL,
    currency      text    NOT NULL,
    pricelist_id  text    NOT NULL,
    tax_included  boolean NOT NULL DEFAULT false,
    created_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> '' AND btrim(pricelist_id) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(name) BETWEEN 1 AND 256
           AND octet_length(pricelist_id) BETWEEN 1 AND 64),
    CHECK (id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z'
           AND pricelist_id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z'),
    CHECK (octet_length(currency) = 3 AND currency COLLATE "C" ~ '^[a-z]{3}\Z')
);
