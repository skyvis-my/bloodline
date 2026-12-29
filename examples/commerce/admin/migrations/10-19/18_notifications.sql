
SET search_path = market, pg_catalog;

CREATE TABLE market.notifications (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    title      text   NOT NULL CHECK (octet_length(title) <= 256),
    message    text   NOT NULL CHECK (octet_length(message) <= 1024),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(title) <> '' AND btrim(message) <> '')
);

CREATE INDEX notifications_recent_idx ON market.notifications (tenant, created_at DESC, id DESC);
