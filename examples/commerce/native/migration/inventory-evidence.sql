-- Load reviewed CSV evidence into these tables in the import session.
CREATE TEMP TABLE IF NOT EXISTS migration_inventory_requirements (
    tenant text NOT NULL,
    order_id text NOT NULL,
    line_id text NOT NULL,
    inventory_source text NOT NULL CHECK (inventory_source IN ('counter','warehouse')),
    inventory_item_id text NOT NULL,
    units_per_item numeric NOT NULL CHECK (units_per_item > 0 AND units_per_item <= 1000000000),
    evidence_ref text NOT NULL CHECK (evidence_ref COLLATE "C" ~ '^[A-Za-z0-9][A-Za-z0-9._:/-]{0,199}$'),
    CHECK (inventory_source <> 'counter' OR units_per_item = 1),
    PRIMARY KEY (tenant,order_id,line_id,inventory_item_id)
) ON COMMIT PRESERVE ROWS;

CREATE TEMP TABLE IF NOT EXISTS migration_inventory_evidence (
    tenant text NOT NULL,
    order_id text NOT NULL,
    line_id text NOT NULL,
    stock_level_id text NOT NULL,
    quantity numeric NOT NULL CHECK (quantity > 0 AND quantity <= 1000000000),
    evidence_ref text NOT NULL CHECK (evidence_ref COLLATE "C" ~ '^[A-Za-z0-9][A-Za-z0-9._:/-]{0,199}$'),
    PRIMARY KEY (tenant,order_id,line_id,stock_level_id)
) ON COMMIT PRESERVE ROWS;
