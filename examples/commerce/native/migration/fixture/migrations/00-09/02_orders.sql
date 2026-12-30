


SET search_path = market, pg_catalog;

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

CREATE TABLE market.receipts (
    tenant      text NOT NULL,
    subject     text NOT NULL,
    request_key text NOT NULL,
    cart_id     text NOT NULL,
    expected    bigint NOT NULL CHECK (expected > 0),
    PRIMARY KEY (tenant, subject, request_key),
    CHECK (btrim(tenant) <> '' AND btrim(subject) <> '' AND btrim(request_key) <> '')
);

CREATE TABLE market.outbox (
    seq        bigserial PRIMARY KEY,
    tenant     text   NOT NULL,
    order_id   text   NOT NULL,
    kind       text   NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (btrim(tenant) <> '' AND btrim(order_id) <> '' AND btrim(kind) <> '')
);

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
