-- Admin order claims for the market schema. Apply after 02_orders.sql, which owns the order a
-- claim is raised against; the pair the foreign key needs is that table's primary key. As in the
-- other migrations here, everything is qualified and the search_path is pinned, and no grants are
-- declared: provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per claim an operator raises on an order. id is issued by market.claims and never
-- rewritten, so a claim stays addressable after the order moves on. kind carries the two forms a
-- claim takes here: money back on a paid order, or goods sent again. amount is in the order's
-- minor units, and currency is copied from the order at write time rather than sent with the
-- claim, so a row cannot record a refund in a currency the order was not paid in.
--
-- A claim is a record of intent, not a settlement: nothing here moves money or stock, and a row is
-- never updated. The bound that an amount stay within what the order totalled is settled by the
-- write in market.claims.create, which reads the order's own quote, because a table CHECK cannot
-- reach another table. The bounds on the row itself live here, so a claim written by any other
-- route is still one of the two kinds and priced in whole minor units.
CREATE TABLE market.claims (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    order_id   text   NOT NULL,
    kind       text   NOT NULL CHECK (kind IN ('refund', 'fulfillment')),
    amount     bigint NOT NULL CHECK (amount >= 0),
    currency   text   NOT NULL,
    note       text   NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(order_id) <> ''
        AND btrim(currency) <> '' AND btrim(note) <> ''),
    -- A refund that gives back nothing settles nothing; a re-delivery is the claim that carries no
    -- money, so zero is its shape and not a rounding of a refund.
    CHECK (amount > 0 OR kind = 'fulfillment'),
    FOREIGN KEY (tenant, order_id) REFERENCES market.orders(tenant, id)
);

-- A claim is read back per order as well as per tenant. The primary key leads with tenant and id,
-- so the order side needs its own access path, as market.lines and market.audit do.
CREATE INDEX claims_order_idx ON market.claims (tenant, order_id);
