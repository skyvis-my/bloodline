
SET search_path = market, pg_catalog;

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
