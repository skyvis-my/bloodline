
SET search_path = market, pg_catalog;

CREATE TABLE market.channels (
    tenant     text    NOT NULL,
    id         text    NOT NULL CHECK (length(id) <= 64),
    name       text    NOT NULL CHECK (length(name) <= 256),
    kind       text    NOT NULL
             CHECK (kind IN ('online', 'retail', 'wholesale', 'marketplace')),
    currency   text    NOT NULL
             CHECK (octet_length(currency) = 3
                AND translate(currency, 'abcdefghijklmnopqrstuvwxyz', '') = ''),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> '')
);
