
SET search_path = market, pg_catalog;

CREATE TABLE market.variant_inventory (
    tenant            text   NOT NULL,
    variant_id        text   NOT NULL,
    inventory_item_id text   NOT NULL,
    required_quantity bigint NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, variant_id, inventory_item_id),
    CHECK (btrim(tenant) <> ''),
    CHECK (octet_length(variant_id) BETWEEN 1 AND 64 AND octet_length(inventory_item_id) BETWEEN 1 AND 64),
    CHECK (required_quantity BETWEEN 1 AND 1000000000),
    FOREIGN KEY (tenant, variant_id) REFERENCES market.variants(tenant, id)
        ON DELETE CASCADE,
    FOREIGN KEY (tenant, inventory_item_id) REFERENCES market.products(tenant, id)
);

CREATE INDEX variant_inventory_item_idx ON market.variant_inventory (tenant, inventory_item_id, variant_id);
