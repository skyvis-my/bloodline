
SET search_path = market, pg_catalog;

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
