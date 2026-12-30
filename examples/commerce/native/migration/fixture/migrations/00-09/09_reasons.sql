
SET search_path = market, pg_catalog;

CREATE TABLE market.reasons (
    tenant      text    NOT NULL,
    id          text    NOT NULL,
    value       text    NOT NULL,
    label       text    NOT NULL,
    description text    NOT NULL DEFAULT '',
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(value) <> '' AND btrim(label) <> ''),
    UNIQUE (tenant, value)
);
