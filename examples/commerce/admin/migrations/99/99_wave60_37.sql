SET search_path = market, pg_catalog;

-- Wave 60 row 37: operator holds that name a stock location.
--
-- `market.reservations` counts units against the product balance and `market.checkout_holds`
-- counts units a shopper's cart took at a location, so neither can record an operator hold at
-- a shelf without a cart. This table carries only the location-aware holds and keeps the two
-- existing recorders untouched.
--
-- Additive only: no column, constraint or row of an existing table or view changes. The level
-- a hold points at is required by the foreign key, so a hold cannot outlive its shelf.
CREATE TABLE market.location_holds (
    tenant            text    NOT NULL,
    id                text    NOT NULL DEFAULT 'res_'||replace(gen_random_uuid()::text,'-',''),
    inventory_item_id text    NOT NULL,
    location_id       text    NOT NULL,
    line_item_id      text,
    description       text,
    quantity          numeric NOT NULL,
    created_at        timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at        timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64),
    CHECK (octet_length(inventory_item_id) BETWEEN 1 AND 64
        AND octet_length(location_id) BETWEEN 1 AND 64),
    CHECK (line_item_id IS NULL OR octet_length(line_item_id) BETWEEN 1 AND 64),
    CHECK (description IS NULL OR octet_length(description) BETWEEN 1 AND 512),
    CHECK (quantity BETWEEN 1 AND 1000000000 AND scale(quantity) <= 9),
    FOREIGN KEY (tenant, inventory_item_id, location_id)
        REFERENCES market.stock_levels(tenant, product, location),
    FOREIGN KEY (tenant, location_id) REFERENCES market.locations(tenant, id)
);

CREATE INDEX location_holds_level_idx ON market.location_holds (tenant, inventory_item_id, location_id);

-- One location hold per cart line and shelf keeps a replayed filing from holding twice what
-- one line asked for. `line_item_id` stays nullable: an operator hold without a line is its
-- own record and is never folded into another.
CREATE UNIQUE INDEX location_holds_line_idx ON market.location_holds
    (tenant, inventory_item_id, location_id, line_item_id) WHERE line_item_id IS NOT NULL;

-- `market.reservation_documents` (99_inventory_holds.sql) keeps both original branches and
-- their columns exactly as defined there; the third branch adds the location holds so that
-- every reservation reader sees one reservation surface. The column list, order and types are
-- unchanged, which is what makes CREATE OR REPLACE legal here.
CREATE OR REPLACE VIEW market.reservation_documents AS
SELECT tenant,id,jsonb_build_object('id',id,'product_id',product_id,'quantity',quantity,'created_at',created_at) AS document
FROM market.reservations
UNION ALL
SELECT h.tenant,h.id,jsonb_build_object('id',h.id,'line_item_id',h.line_id,'location_id',h.location_id,
    'inventory_item_id',h.product_id,'quantity',h.quantity,'created_at',h.created_at,
    'inventory_item',jsonb_build_object('id',h.product_id,'sku',h.product_id,'unit_of_measure',item.unit_of_measure,
        'reserved_quantity',totals.held,'stocked_quantity',totals.stocked))
FROM market.checkout_holds h JOIN market.products item ON item.tenant=h.tenant AND item.id=h.product_id CROSS JOIN LATERAL (
    SELECT sum(reserved) AS held,sum(available+reserved) AS stocked
    FROM market.stock_levels s WHERE s.tenant=h.tenant AND s.product=h.product_id
) totals
UNION ALL
SELECT k.tenant,k.id,jsonb_build_object('id',k.id,'line_item_id',k.line_item_id,'location_id',k.location_id,
    'inventory_item_id',k.inventory_item_id,'description',k.description,'metadata',NULL,
    'quantity',k.quantity,'created_at',k.created_at,'updated_at',k.updated_at,
    'inventory_item',jsonb_build_object('id',k.inventory_item_id,'sku',k.inventory_item_id,'unit_of_measure',item.unit_of_measure,
        'reserved_quantity',totals.held,'stocked_quantity',totals.stocked))
FROM market.location_holds k JOIN market.products item ON item.tenant=k.tenant AND item.id=k.inventory_item_id CROSS JOIN LATERAL (
    SELECT sum(reserved) AS held,sum(available+reserved) AS stocked
    FROM market.stock_levels s WHERE s.tenant=k.tenant AND s.product=k.inventory_item_id
) totals;
