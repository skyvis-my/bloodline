-- Inventory levels per stock location for the market tenant model. Apply after 01_catalog.sql, which creates
-- the market schema pinned below and the products being counted, and after 13_locations.sql, which registers
-- the locations they sit at. 02_orders.sql is not a prerequisite: no column here names a cart or an order.
-- As in the other migrations, everything is qualified and no grants are declared: provisioning decides which
-- logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per product counted at one location, which is the Medusa stock-level invariant. id is the handle
-- market.stocklevels.get takes; the pair an operator counts against is (product, location), so both are
-- fenced. A second row for the same pair would give a quote two answers for one shelf, and a level naming an
-- unregistered location or an unlisted product could never be read back through the registry that owns it.
--
-- The handle and quantity widths restate the parser's own bounds at the boundary, as market.locations does,
-- so a write that reached this table without going through market.stocklevels.create still cannot register a
-- handle no path can name or a count no screen can carry. Handles count octets, because the parser bounds
-- bytes and a handle another login wrote has to clear the same ceiling to reach one response.
--
-- available and reserved are the two stored numbers; in_stock is their sum, derived in the read rather than
-- kept as a third column that could fall out of step with the pair it is supposed to equal.
--
-- Deleting a location or a product is restricted rather than cascading: a count that silently disappears
-- with the shelf it was taken on is indistinguishable from a count that was corrected to zero.
CREATE TABLE market.stock_levels (
    tenant    text   NOT NULL,
    id        text   NOT NULL,
    product   text   NOT NULL,
    location  text   NOT NULL,
    available bigint NOT NULL,
    reserved  bigint NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, product, location),
    FOREIGN KEY (tenant, product) REFERENCES market.products(tenant, id),
    FOREIGN KEY (tenant, location) REFERENCES market.locations(tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> ''),
    -- The product and location handles carry the parser's bound too, not just the key. market.products puts
    -- no ceiling on its own id, so without this a write from another login could count a product this
    -- module can never name in a body. locations already restricts its own handle the same way.
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(product) BETWEEN 1 AND 64
           AND octet_length(location) BETWEEN 1 AND 64),
    -- Both ceilings are the parser's QUANTITY_LIMIT. Their sum stays well short of a bigint, so the derived
    -- in_stock cannot overflow on the way out of a row the writer accepted.
    CHECK (available BETWEEN 0 AND 1000000000 AND reserved BETWEEN 0 AND 1000000000)
);

-- The primary key leads with tenant and orders by id within it, which is the access path list() reads in
-- handle order, and the unique key serves the count side of both reads as well as the product FK check. The
-- location side needs its own index: it is the one lookup neither key leads with, and it is what the FK check
-- on removing a location has to walk.
CREATE INDEX stock_levels_location_idx ON market.stock_levels (tenant, location);
