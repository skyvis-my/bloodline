
SET search_path = market, pg_catalog;

CREATE TABLE market.artifacts (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    name       text    NOT NULL,
    media_type text    NOT NULL,
    size       bigint  NOT NULL,
    content    text    NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(name) BETWEEN 1 AND 256
        AND octet_length(media_type) BETWEEN 1 AND 128 AND octet_length(content) BETWEEN 0 AND 65536),
    CHECK (size BETWEEN 0 AND 65536 AND size = octet_length(content)),
    CHECK (id COLLATE "C" ~ '^[a-z0-9_-]+$' AND
           name COLLATE "C" !~ '[/\\]' AND
           media_type COLLATE "C" ~
               '^[a-z0-9!#$%&''*+.^_|~-]+/[a-z0-9!#$%&''*+.^_|~-]+(; *[a-z0-9!#$%&''*+.^_|~-]+=[a-z0-9!#$%&''*+.^_|~:=A-Z-]+)*$')
);

CREATE INDEX artifacts_recent_idx ON market.artifacts (tenant, created_at DESC, id);
