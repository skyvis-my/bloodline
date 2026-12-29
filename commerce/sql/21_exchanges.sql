-- Admin order exchange requests for the market schema. Apply after 02_orders.sql, which owns the order an
-- exchange is recorded against and the (tenant, id) pair its foreign key needs, and so after
-- 01_catalog.sql, which owns the schema and the product an exchange asks to send out. As in the other
-- migrations here, everything is qualified and the search_path is pinned, and no grants are declared:
-- provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per exchange an operator records on a committed order: `quantity` units of `product_id` come
-- back and `replacement` goes out in their place. A row is a record of intent, not a settlement. Nothing
-- here moves money or stock and a row is never updated, so there is no status to carry and no decided_at
-- to pair with one; `currency` is absent because an exchange prices nothing, and `subject` is absent
-- because the order the row names already says whose it is.
--
-- The bounds that need a second table stay with the writer. That `product_id` is a line the order
-- actually carried, that `quantity` does not exceed the units bought of it, and that `replacement` is a
-- product the tenant sells are all settled inside the one statement in market.exchanges.create, because a
-- table CHECK cannot reach another table. The bounds on the row itself live here, so an exchange written
-- by any other route still names two different products and a whole number of units inside the per-line
-- count a cart refuses to exceed.
CREATE TABLE market.exchanges (
    tenant      text    NOT NULL,
    id          text    NOT NULL,
    order_id    text    NOT NULL,
    product_id  text    NOT NULL,
    replacement text    NOT NULL,
    quantity    integer NOT NULL CHECK (quantity BETWEEN 1 AND 99),
    note        text    NOT NULL,
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(order_id) <> ''
        AND btrim(product_id) <> '' AND btrim(replacement) <> '' AND btrim(note) <> ''),
    -- The same width market.exchanges NOTE_MAX refuses at, restated so no other writer exceeds it.
    CHECK (octet_length(note) <= 1024),
    -- Sending the same good back out is a re-delivery, and market.claims is where that is recorded.
    CHECK (product_id <> replacement),
    FOREIGN KEY (tenant, order_id) REFERENCES market.orders(tenant, id)
);

-- An exchange is read back per order as well as per tenant. The primary key leads with tenant and id, so
-- the order side needs its own access path, as market.lines, market.audit and market.claims do, and it is
-- also the path the foreign key check takes.
CREATE INDEX exchanges_order_idx ON market.exchanges (tenant, order_id);
