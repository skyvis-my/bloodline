ALTER TABLE market.carts ADD COLUMN customer_subject text,
    ADD FOREIGN KEY (tenant, customer_subject) REFERENCES market.customers(tenant, subject);
ALTER TABLE market.payment_sessions ADD COLUMN data jsonb NOT NULL DEFAULT '{}';
CREATE VIEW market.product_options AS
    SELECT v.tenant, pair.key AS id, jsonb_agg(DISTINCT pair.value ORDER BY pair.value) AS values
    FROM market.variants v CROSS JOIN LATERAL jsonb_each(v.options) pair
    GROUP BY v.tenant, pair.key;
