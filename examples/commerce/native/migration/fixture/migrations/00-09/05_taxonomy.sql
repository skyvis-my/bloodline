
SET search_path = market, pg_catalog;

CREATE TABLE market.taxonomy (
    tenant      text    NOT NULL,
    id          text    NOT NULL,
    kind        text    NOT NULL,
    name        text    NOT NULL,
    description text,
    parent_id   text,
    rank        bigint  NOT NULL DEFAULT 0,
    is_active   boolean NOT NULL DEFAULT true,
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, kind, name),
    CHECK (kind IN ('category', 'collection', 'tag', 'type')),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(name) <> ''),
    CHECK (rank BETWEEN 0 AND 1000000000),
    CHECK (parent_id IS NULL OR kind = 'category'),
    CHECK (rank = 0 OR kind = 'category'),
    CHECK (is_active OR kind = 'category'),
    CHECK (description IS NULL OR kind IN ('category', 'type')),
    CHECK (parent_id IS NULL OR parent_id <> id),
    FOREIGN KEY (tenant, parent_id) REFERENCES market.taxonomy (tenant, id)
);


CREATE INDEX taxonomy_rank_idx ON market.taxonomy (tenant, kind, rank, id);
