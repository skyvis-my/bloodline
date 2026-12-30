
SET search_path = market, pg_catalog;

CREATE TABLE market.edits (
    tenant      text   NOT NULL,
    id          text   NOT NULL,
    order_id    text   NOT NULL,
    status      text   NOT NULL DEFAULT 'proposed'
                CHECK (status IN ('proposed', 'applied')),
    requested   text   NOT NULL
                CHECK (requested IN ('placed', 'shipped', 'delivered', 'cancelled')),
    note        text   NOT NULL DEFAULT ''
                CHECK (octet_length(note) BETWEEN 0 AND 512),
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    applied_at  timestamp with time zone,
    PRIMARY KEY (tenant, id),
    FOREIGN KEY (tenant, order_id) REFERENCES market.orders(tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(order_id) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(order_id) BETWEEN 1 AND 64),
    CHECK ((status = 'applied') = (applied_at IS NOT NULL))
);
