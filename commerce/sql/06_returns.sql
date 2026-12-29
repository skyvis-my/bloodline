-- Return requests for the market tenant model. Apply after 02_orders.sql, which owns the delivered order a
-- request is filed against, and so after 01_catalog.sql, which owns the schema. As in those migrations, no
-- grants are declared here: provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per order a customer asks to send back. A request carries its order and the subject who placed
-- it, so a reader never rejoins orders to learn whose return this is. (tenant, order_id) is unique: one
-- order holds one request, a second POST is the duplicate it looks like, and that pair is also the access
-- path the foreign key needs. The reason bound is the same 512 bytes market.returns REASON_MAX refuses at,
-- restated so no other writer can exceed it, and approved_at stands exactly when the status says a
-- decision was made, so neither half of that pair is recorded without the other.
CREATE TABLE market.returns (
    tenant       text   NOT NULL,
    id           text   NOT NULL,
    subject      text   NOT NULL,
    order_id     text   NOT NULL,
    reason       text   NOT NULL,
    status       text   NOT NULL DEFAULT 'requested'
               CHECK (status IN ('requested', 'approved')),
    created_at   timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    approved_at  timestamp with time zone,
    PRIMARY KEY (tenant, id),
    CONSTRAINT returns_order_unique UNIQUE (tenant, order_id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(subject) <> '' AND btrim(order_id) <> ''),
    CHECK (btrim(reason) <> '' AND octet_length(reason) <= 512),
    CHECK ((status = 'approved') = (approved_at IS NOT NULL)),
    FOREIGN KEY (tenant, order_id) REFERENCES market.orders(tenant, id)
);
