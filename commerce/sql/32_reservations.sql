-- Stock reservations for the market tenant model. Apply after 01_catalog.sql, which creates the market
-- schema and owns market.products, the (tenant, id) pair every hold draws its units from. The number is its
-- place in the migration series this schema is growing toward, so it applies last and reads nothing the
-- migrations between add: a hold is against the product counter alone, not against a cart, an order, or the
-- location registry in 13_locations.sql. As in the other migrations, everything is qualified and no grants
-- are declared: provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per open hold on one product. id is the handle market.reservations.get and market.reservations.remove
-- take, so the pair is the key every read goes through and one handle means one hold per tenant rather than
-- one across the store. The widths restate the parser's own bounds at the boundary, as market.locations and
-- market.variants do, so a write that reached this table without going through market.reservations.create
-- still cannot file a handle no path can name. They count octets rather than characters because the parser
-- bounds bytes, and a handle another login wrote has to clear the same ceiling to reach one response.
--
-- quantity is bigint, not the integer market.lines uses: a line counts what one cart orders, while a hold
-- spans a restock cycle and is released by handle rather than by checkout. The ceiling is the bound the
-- writer checks on the argument and market.admin.RESTOCK_LIMIT puts on an increment, so a hold cannot take
-- more than one correction is allowed to give back, and the sum of many holds stays clear of the counter it
-- lands in.
--
-- There is deliberately no column for what is available. market.products.stock is the only number a buyer
-- is quoted, and this table records why it is lower than it was; a second counter here would be a second
-- answer to "how much is left", and the two would drift the first time one moved without the other. That is
-- also why nothing here ties quantity to stock: a CHECK cannot read another table, and the fence belongs on
-- the statement that moves the counter, where it is decided against the row the writer actually holds
-- (market.reservations.create subtracts under stock >= quantity).
--
-- The foreign key is the default RESTRICT with no cascade, so a product with a hold open cannot be dropped.
-- That is what makes release-on-remove total: the row the units go back to is there whenever the hold is
-- deleted, and no product removal can strand units that no longer exist to be restored.
--
-- No status, expiry, or released_at column: the row is the hold, and removing it is the only release. A hold
-- that must lapse is removed by a writer that decides so, which is a policy above this ledger. Nothing is
-- amended in place either, so there is no updated_at to keep honest: re-filing a handle is a conflict, and
-- changing what is held is a release followed by a new filing, each of which moves the counter once.
CREATE TABLE market.reservations (
    tenant     text    NOT NULL,
    id         text    NOT NULL,
    product_id text    NOT NULL,
    quantity   bigint  NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(product_id) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(product_id) BETWEEN 1 AND 64),
    CHECK (quantity BETWEEN 1 AND 1000000000),
    FOREIGN KEY (tenant, product_id) REFERENCES market.products(tenant, id)
);

-- The primary key leads with tenant and orders by id within it, which is the access path list() reads in
-- handle order. The product side needs its own index for the questions this ledger is kept to answer — which
-- holds are open on one product, and how much of its stock is spoken for — and it is what the foreign key
-- check scans when a product is finally removed, the same job variants_product_idx and lines_product_idx do
-- for their tables. Nothing is unique beside the key: one product may be held under any number of handles,
-- which is the point of the table.
CREATE INDEX reservations_product_idx ON market.reservations (tenant, product_id);
