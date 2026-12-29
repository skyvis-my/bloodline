-- Offer and hand-over records for customer order transfers. Apply after 02_orders.sql, which owns
-- market.orders and the (tenant, id) pair a transfer names. Like the migrations before it,
-- everything is qualified and the search_path is pinned, so a stray public schema on the
-- migration login cannot redirect a write. No grants are declared here: provisioning decides
-- which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per order that has been offered to another customer. The key is the order rather than
-- the offer: an order carries at most one open request at a time, and re-offering after a
-- decision rewrites this row. Each decision is separately recorded in market.audit and
-- market.outbox, which is where the earlier offers of one order stay readable.
--
-- from_subject is the owner at the moment the offer was made, and the accept that hands the order
-- over re-checks it against market.orders.subject in the same statement, so a row cannot move an
-- order that changed hands underneath it. The foreign key is on the (tenant, order_id) pair, so a
-- transfer cannot name another tenant's order, and it points at orders rather than carts because
-- only a committed order changes hands. Neither subject column is a foreign key into
-- market.customers, the way orders.subject and addresses.subject are not: a shopper is a pair these
-- statements carry rather than a row this table depends on, and a recipient only has to exist by the
-- time they accept. Every read this table serves is keyed on (tenant, order_id), so the primary key
-- is the whole access path.
CREATE TABLE market.transfers (
    tenant         text   NOT NULL,
    order_id       text   NOT NULL,
    from_subject   text   NOT NULL,
    to_subject     text   NOT NULL,
    status         text   NOT NULL DEFAULT 'pending'
                   CHECK (status IN ('pending', 'accepted', 'declined', 'cancelled')),
    created_at     timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, order_id),
    CHECK (btrim(tenant) <> '' AND btrim(order_id) <> '' AND btrim(from_subject) <> ''
        AND btrim(to_subject) <> ''),
    CHECK (from_subject <> to_subject),
    FOREIGN KEY (tenant, order_id) REFERENCES market.orders(tenant, id)
);
