
SET search_path = market, pg_catalog;

CREATE TABLE market.refundreasons (
    tenant      text    NOT NULL,
    id          text    NOT NULL,
    label       text    NOT NULL,
    description text    NOT NULL DEFAULT '',
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(label) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(label) BETWEEN 1 AND 128
        AND octet_length(description) <= 1024),
    CHECK (id COLLATE "C" ~ '^[a-z0-9_-]+$')
);
