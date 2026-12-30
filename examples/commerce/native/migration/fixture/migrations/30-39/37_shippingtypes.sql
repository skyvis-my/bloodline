
SET search_path = market, pg_catalog;

CREATE TABLE market.shippingtypes (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    name       text    NOT NULL,
    kind       text    NOT NULL
             CHECK (kind IN ('delivery', 'pickup', 'return')),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> ''),
    CHECK (octet_length(name) BETWEEN 1 AND 256),
    CHECK (id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z')
);
