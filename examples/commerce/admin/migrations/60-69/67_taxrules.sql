
SET search_path = market, pg_catalog;

CREATE TABLE market.tax_rate_rules (
    tenant        text    NOT NULL,
    id            text    NOT NULL,
    rate_id       text    NOT NULL,
    reference     text    NOT NULL,
    reference_id  text    NOT NULL,
    created_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, rate_id, reference, reference_id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(reference) <> '' AND btrim(reference_id) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(reference) BETWEEN 1 AND 64
           AND octet_length(reference_id) BETWEEN 1 AND 128),
    CHECK (reference COLLATE "C" ~ '^[a-z][a-z0-9_-]{0,63}$'),
    CHECK (reference_id !~ '[[:cntrl:]]'),
    FOREIGN KEY (tenant, rate_id) REFERENCES market.taxrates(tenant, id) ON DELETE CASCADE
);
