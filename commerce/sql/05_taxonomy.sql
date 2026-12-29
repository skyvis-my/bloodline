-- Taxonomy migration for the market tenant model. Medusa groups products four ways
-- -- categories, collections, tags and product types -- and all four live in one table
-- here, because one reader (`market.taxonomy`) takes the kind as an argument and every
-- domain is addressed the same way: a tenant, a kind and an id. Apply after
-- 01_catalog.sql, which creates the schema. Names are qualified and the search_path is
-- pinned, so a stray public schema on the migration login cannot redirect a write, and no
-- grants are declared: provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per entry in one of the four domains. `kind` is the discriminator every read
-- filters on, and the CHECK repeats the list the module reads from, so a row written
-- outside it cannot name a fifth domain; adding one is a change in both places. Ids are
-- issued with their kind's own prefix, which is what lets one primary key serve all four
-- and lets a value say at a glance which domain it belongs to.
--
-- `name` is the entry: a category, collection, tag or type is what an operator navigates
-- by, so the same kind under one tenant cannot hold the name twice. There is no rename
-- path in this release, so the pair is what a create is checked against and what a clash
-- reads back as. `description` is optional prose and is spelled as NULL rather than as an
-- empty string, so a read cannot present a description that says nothing.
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
    -- Only a category nests, and only a category is ordered, switched off, or given prose.
    -- A row that carries one of these for another kind has a default that was written
    -- explicitly as something else, which is the mistake these four checks catch.
    CHECK (parent_id IS NULL OR kind = 'category'),
    CHECK (rank = 0 OR kind = 'category'),
    CHECK (is_active OR kind = 'category'),
    CHECK (description IS NULL OR kind IN ('category', 'type')),
    -- A parent is another row under the same tenant, and never the row itself. That the
    -- parent is itself a category is the writer's business, the way a status transition is:
    -- the create path reads the parent back as a category before it links, and this key is
    -- what stops a link to a row that was never there. With no delete path, the default
    -- NO ACTION also keeps a parent from being pulled out from under its children.
    CHECK (parent_id IS NULL OR parent_id <> id),
    FOREIGN KEY (tenant, parent_id) REFERENCES market.taxonomy (tenant, id)
);

-- Free-form `metadata` is left out on purpose, the way real settlement is left out of the
-- release: every column here is one a read shows or filters on, and a document nobody has
-- said what they will query would put the list order outside the index below.

-- The list read takes a kind and returns it in sibling order, so the ranking columns need
-- their own access path; the primary key already serves a read by id and the foreign key
-- check on a parent, and the unique pair backs the name check a create is settled against.
CREATE INDEX taxonomy_rank_idx ON market.taxonomy (tenant, kind, rank, id);
