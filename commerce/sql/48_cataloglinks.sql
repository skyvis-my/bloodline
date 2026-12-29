-- Product-to-taxonomy links for the market tenant model. Apply after 05_taxonomy.sql, which owns
-- market.taxonomy and the (tenant, id) pair an entry is addressed by, and after 01_catalog.sql, which creates
-- the market schema pinned below and owns market.products, the other end of every row. 02_orders.sql is not a
-- prerequisite: no column here names a cart or an order. The number is this migration's place in the series
-- the schema is growing toward. As in the other migrations, everything is qualified and the search_path is
-- pinned, and no grants are declared: provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per product and one entry it carries, which is the whole table: a link names no further fact, so the
-- pair is the key and there is nothing for a surrogate handle to address. `kind` is repeated from
-- market.taxonomy rather than read through the foreign key, because both reads this serves ask for a kind by
-- name -- a product page taking its four sets, a category page taking its products -- and carrying it is what
-- lets either walk one index instead of joining the entries first. The cost is that the pair can disagree with
-- the row it points at, and that is settled by the writer, the same way 05_taxonomy.sql leaves it to
-- market.taxonomy.create to check that a parent is a category: market.cataloglinks.update reads each entry back
-- under the kind the body named it with, so a mismatch is refused before a row lands.
--
-- The widths restate the parser's own bounds at the boundary, as market.locations does, so a write that reached
-- this table without going through market.cataloglinks.update still cannot name a product or an entry no path
-- can address. They count octets rather than characters because the parser bounds bytes.
--
-- No stamp is kept. Every read is the set whole, and nothing in this release asks when a pair landed, so a
-- created_at column would be rewritten by the clear-and-refill below without ever being read as evidence of
-- anything.
CREATE TABLE market.catalog_links (
    tenant      text NOT NULL,
    product_id  text NOT NULL,
    kind        text NOT NULL,
    taxonomy_id text NOT NULL,
    PRIMARY KEY (tenant, product_id, kind, taxonomy_id),
    CHECK (btrim(tenant) <> '' AND btrim(product_id) <> '' AND btrim(taxonomy_id) <> ''),
    CHECK (octet_length(product_id) BETWEEN 1 AND 64 AND octet_length(taxonomy_id) BETWEEN 1 AND 64),
    -- The same domain list market.taxonomy and market.cataloglinks both read from. A fifth domain is a change
    -- in all three places, which is the point of stating it here.
    CHECK (kind IN ('category', 'collection', 'tag', 'type')),
    -- A link is a fact about the product, not a count somebody took, so there is nothing left to explain once
    -- the product is gone and the set leaves with it. An entry is the other direction: it outlives every
    -- product that names it, and deleting one from under the products that carry it would empty a category
    -- page quietly, so the removal is restricted to a writer that has unlinked the products first.
    FOREIGN KEY (tenant, product_id) REFERENCES market.products(tenant, id)
        ON DELETE CASCADE,
    FOREIGN KEY (tenant, taxonomy_id) REFERENCES market.taxonomy(tenant, id)
);

-- One type per product: a type answers what kind of thing a product is, and a product carrying two has no single
-- answer to give a filter. market.cataloglinks.parse refuses a second one in the body; this key is the one a
-- write that skipped the module cannot get past. It is partial because the rule belongs to one domain and to no
-- other -- the primary key above is what bounds a category, a collection or a tag to one row per product.
CREATE UNIQUE INDEX catalog_links_type_idx ON market.catalog_links (tenant, product_id, kind)
    WHERE kind = 'type';

-- The primary key leads with tenant and product, so it serves the product page whole and orders its links by
-- kind inside the read. The entry side needs its own access path: it is the lookup no key leads with, it is
-- what a category or a tag page reads to list products, and it is what the restricted foreign key on removing
-- an entry has to walk.
CREATE INDEX catalog_links_entry_idx ON market.catalog_links (tenant, kind, taxonomy_id, product_id);
