
SET search_path = market, pg_catalog;

CREATE TABLE market.property_labels (
    tenant       text    NOT NULL,
    id           text    NOT NULL,
    entity       text    NOT NULL,
    property     text    NOT NULL,
    label        text    NOT NULL,
    description  text,
    created_at   timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at   timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64),
    CHECK (id COLLATE "C" ~ '^plabel_[0-9a-f]{32}$'),
    CHECK (entity COLLATE "C" ~ '^[a-z][A-Za-z0-9_]{0,63}$'),
    CHECK (property COLLATE "C" ~ '^[a-z][A-Za-z0-9_.]{0,63}$'),
    CHECK (btrim(label) <> '' AND octet_length(label) BETWEEN 1 AND 512),
    CHECK (description IS NULL OR octet_length(description) <= 1024)
);

CREATE UNIQUE INDEX property_labels_pair ON market.property_labels (tenant, entity, property);
