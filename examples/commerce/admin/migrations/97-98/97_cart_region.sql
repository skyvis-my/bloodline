ALTER TABLE market.carts ADD COLUMN region_id text,
    ADD FOREIGN KEY (tenant,region_id) REFERENCES market.regions(tenant,id)
        ON DELETE SET NULL (region_id);
CREATE INDEX cart_region ON market.carts(tenant,region_id) WHERE region_id IS NOT NULL;

CREATE VIEW market.store_carts AS
SELECT c.tenant,c.subject,c.id,
    jsonb_build_object('id',c.id,'version',c.version,'completed',c.completed,
        'items',COALESCE((SELECT jsonb_agg(jsonb_build_object(
            'product_id',l.product_id,'quantity',l.quantity,'title',p.title,'unit_price',p.unit_price)
            ORDER BY l.product_id)
            FROM market.lines l JOIN market.products p ON p.tenant=l.tenant AND p.id=l.product_id
            WHERE l.tenant=c.tenant AND l.cart_id=c.id),'[]'::jsonb),
        'quote',c.quote) ||
    CASE WHEN c.email IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('email',c.email) END ||
    CASE WHEN r.id IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('region_id',r.id,
        'region',jsonb_build_object('id',r.id,'name',r.name,'currency_code',r.currency,
            'created_at',r.created_at)) END AS document
FROM market.carts c LEFT JOIN market.regions r ON r.tenant=c.tenant AND r.id=c.region_id;
