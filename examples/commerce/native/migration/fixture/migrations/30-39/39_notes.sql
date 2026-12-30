
SET search_path = market, pg_catalog;

CREATE TABLE market.notes (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    author     text    NOT NULL,
    content    text    NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(author) <> '' AND btrim(content) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(author) BETWEEN 1 AND 256
        AND octet_length(content) BETWEEN 1 AND 1024)
);

CREATE INDEX notes_recent_idx ON market.notes (tenant, created_at DESC, id DESC);
