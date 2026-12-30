
SET search_path = market, pg_catalog;

CREATE TABLE market.translations (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    locale     text    NOT NULL,
    value      text    NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(locale) <> '' AND btrim(value) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(value) BETWEEN 1 AND 1024),
    CHECK (locale COLLATE "C" ~ '^[a-z]{2,3}(-[A-Z]{2}|-[0-9]{3})?$'),
    CHECK (id COLLATE "C" ~ '^[a-z0-9_-]+$')
);
