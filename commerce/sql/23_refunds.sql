-- Admin refund requests for the market schema. Apply after 02_orders.sql, which owns the order every
-- refund is measured against and the (tenant, id) pair its foreign key needs. As in the other migrations
-- here, everything is qualified and the search_path is pinned, and no grants are declared: provisioning
-- decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per refund an operator raises on an order. id is issued by market.refunds and never rewritten,
-- so a refund stays addressable after the order moves on. order_id is the cart the order came from, so a
-- refund cannot be attached to another tenant's order, and currency is copied from that order at write
-- time rather than sent with the request, so a row cannot price a refund in a unit the order was not paid
-- in. amount is in that currency's minor units. A row is never updated: a correction is a second request,
-- the way a claim in market.claims is one, and the sum a refund read takes is only honest while that holds.
--
-- The rule this table exists for is that a tenant's refunds against one order never add up to more than
-- what that order totalled. That cannot be a CHECK: it compares the other rows for the order against a
-- value carried on market.orders, and a constraint sees only the row it guards. So the cap belongs to
-- market.refunds.create, which locks the order row for the length of the write and reads the total and
-- the running sum under that lock. The bounds on the row itself live here, so a refund that reached the
-- table by any other route is still a positive whole number of minor units with a reason attached.
CREATE TABLE market.refunds (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    order_id   text   NOT NULL,
    amount     bigint NOT NULL CHECK (amount > 0),
    currency   text   NOT NULL,
    reason     text   NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(order_id) <> ''
        AND btrim(currency) <> '' AND btrim(reason) <> ''),
    -- The same 512 bytes market.refunds REASON_LIMIT refuses at, restated so no other writer can exceed
    -- it. A refund reason is the operator's note for the record, not prose without an end.
    CHECK (octet_length(reason) <= 512),
    FOREIGN KEY (tenant, order_id) REFERENCES market.orders(tenant, id)
);

-- Refunds are asked about per order as well as per tenant: the window one operator walks, and the sum the
-- cap takes for one order. The primary key leads with tenant and id, so the order side needs its own access
-- path, as market.audit and market.claims do.
CREATE INDEX refunds_order_idx ON market.refunds (tenant, order_id);
