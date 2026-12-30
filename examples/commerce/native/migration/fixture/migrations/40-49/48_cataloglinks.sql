
SET search_path = market, pg_catalog;

CREATE TABLE market.catalog_links (
    tenant      text NOT NULL,
    product_id  text NOT NULL,
    kind        text NOT NULL,
    taxonomy_id text NOT NULL,
    PRIMARY KEY (tenant, product_id, kind, taxonomy_id),
    CHECK (btrim(tenant) <> '' AND btrim(product_id) <> '' AND btrim(taxonomy_id) <> ''),
    CHECK (octet_length(product_id) BETWEEN 1 AND 64 AND octet_length(taxonomy_id) BETWEEN 1 AND 64),
    CHECK (kind IN ('category', 'collection', 'tag', 'type')),
    FOREIGN KEY (tenant, product_id) REFERENCES market.products(tenant, id)
        ON DELETE CASCADE,
    FOREIGN KEY (tenant, taxonomy_id) REFERENCES market.taxonomy(tenant, id)
);

CREATE UNIQUE INDEX catalog_links_type_idx ON market.catalog_links (tenant, product_id, kind)
    WHERE kind = 'type';

CREATE INDEX catalog_links_entry_idx ON market.catalog_links (tenant, kind, taxonomy_id, product_id);
