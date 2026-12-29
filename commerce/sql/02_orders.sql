-- Orders and the checkout evidence trail for the market schema. Apply after
-- 01_catalog.sql, which owns market.carts and the tenant/id pair an order quotes.
-- Everything is qualified and the search_path is pinned, so a stray public schema on
-- the migration login cannot redirect a write. No grants are declared here:
-- provisioning decides which logins reach these tables.



SET search_path = market, pg_catalog;

-- One row per cart the checkout accepted. id is the cart id, so an order and the cart
-- it came from are the same pair for the same tenant and the FK cannot be satisfied by
-- another tenant's cart. Status and payment carry the domains the checkout agrees on;
-- transitions between them stay with the application that writes the row.
CREATE TABLE market.orders (
    tenant   text   NOT NULL,
    id       text   NOT NULL,
    subject  text   NOT NULL,
    status   text   NOT NULL DEFAULT 'placed'
             CHECK (status IN ('placed', 'shipped', 'delivered', 'cancelled')),
    payment  text NOT NULL CHECK (payment IN ('pending', 'authorized')),
    items    jsonb NOT NULL,
    quote    jsonb NOT NULL,
    currency text NOT NULL,
    details  jsonb NOT NULL,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(subject) <> ''),
    FOREIGN KEY (tenant, id) REFERENCES market.carts(tenant, id)
);

-- Reservation of a checkout request, written with the order it authorizes. The
-- (tenant, subject, request_key) key is what a replay reads back instead of charging a
-- second time, so it is the primary key and not an index. No FK to carts: a receipt is
-- the record that the request was seen, and it has to survive the cart it names.
CREATE TABLE market.receipts (
    tenant      text NOT NULL,
    subject     text NOT NULL,
    request_key text NOT NULL,
    cart_id     text NOT NULL,
    expected    bigint NOT NULL CHECK (expected > 0),
    PRIMARY KEY (tenant, subject, request_key),
    CHECK (btrim(tenant) <> '' AND btrim(subject) <> '' AND btrim(request_key) <> '')
);

-- Post-commit events. seq is the cursor a worker reads in order, so it is the key.
CREATE TABLE market.outbox (
    seq        bigserial PRIMARY KEY,
    tenant     text   NOT NULL,
    order_id   text   NOT NULL,
    kind       text   NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (btrim(tenant) <> '' AND btrim(order_id) <> '' AND btrim(kind) <> '')
);

-- Who did what to which order. Read back per order, so that pair gets its own access
-- path; nothing else about a row is addressable and audit rows are never updated.
CREATE TABLE market.audit (
    tenant     text NOT NULL,
    subject    text NOT NULL,
    order_id   text NOT NULL,
    action     text NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (btrim(tenant) <> '' AND btrim(subject) <> '' AND btrim(order_id) <> ''
        AND btrim(action) <> '')
);

CREATE INDEX outbox_order ON market.outbox (tenant, order_id);
CREATE INDEX audit_order  ON market.audit (tenant, order_id);
