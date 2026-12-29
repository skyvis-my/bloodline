-- Order edit proposals for the market tenant model. Apply after 02_orders.sql, which creates market.orders
-- and puts the state domain on its status column that a proposal asks for; 01_catalog.sql owns the market
-- schema pinned below. As in the other migrations, everything is qualified and the search_path is pinned, and
-- no grants are declared: provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per change an operator asks for now and applies later. id is the handle market.edits.get takes, so
-- the pair is the key every read goes through and one handle means one proposal per tenant rather than one
-- across the store. The widths restate the parser's own bounds at the boundary, as market.locations does, so
-- a write that reached this table without going through market.edits.create still cannot register a handle no
-- path can name or a note no listing can carry. They count octets rather than characters because the parser
-- bounds bytes.
--
-- status is the proposal's own state and requested is the order state it asks for, kept apart so a reader
-- never confuses the two. requested repeats the domain 02_orders.sql puts on market.orders.status, which is
-- what lets market.edits.confirm write it without a second test: the CHECK here is the one that can be
-- violated by a row written beside the module, and the order's own CHECK is not reachable by a value this
-- column accepts.
--
-- The reference to market.orders is what makes a proposal an edit of something: unlike a receipt, which has
-- to survive the cart it names, a proposal that never had its order is not evidence of anything, and both
-- reads the module answers with the order id it holds.
CREATE TABLE market.edits (
    tenant      text   NOT NULL,
    id          text   NOT NULL,
    order_id    text   NOT NULL,
    status      text   NOT NULL DEFAULT 'proposed'
                CHECK (status IN ('proposed', 'applied')),
    requested   text   NOT NULL
                CHECK (requested IN ('placed', 'shipped', 'delivered', 'cancelled')),
    note        text   NOT NULL DEFAULT ''
                CHECK (octet_length(note) BETWEEN 0 AND 512),
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    applied_at  timestamp with time zone,
    PRIMARY KEY (tenant, id),
    FOREIGN KEY (tenant, order_id) REFERENCES market.orders(tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(order_id) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(order_id) BETWEEN 1 AND 64),
    -- The stamp exists exactly once the proposal has been applied: an applied row without its moment, and an
    -- open row carrying one, are both a record no reader can explain.
    CHECK ((status = 'applied') = (applied_at IS NOT NULL))
);

-- The primary key leads with tenant and orders by id within it, which is the access path list() reads in
-- handle order. A proposal is looked up by that pair and never by its order, so like market.locations this
-- table needs no second index; an order's own history belongs to market.audit, which is written per action.
