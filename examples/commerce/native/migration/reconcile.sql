CREATE SCHEMA commerce_import;
REVOKE ALL ON SCHEMA commerce_import FROM PUBLIC;
CREATE TABLE commerce_import.run (
    completed_at timestamptz NOT NULL,
    source_tables jsonb NOT NULL,
    reconciliation jsonb NOT NULL
);

CREATE TEMP VIEW reconciliation AS
SELECT subject,source_amount,target_amount
FROM (VALUES
    ('products', (SELECT count(*) FROM market.products), (SELECT count(*) FROM public.product)),
    ('stock units', (SELECT coalesce(sum(stock),0) FROM market.products),
        (SELECT coalesce(sum(d.stocked_quantity),0) FROM product_map p JOIN public.inventory_level d ON d.id='ilevel_' || p.target_id)),
    ('catalog cents', (SELECT coalesce(sum(unit_price),0) FROM market.products),
        (SELECT coalesce(sum(d.amount*100),0) FROM product_map p JOIN public.price d ON d.id='price_' || p.target_id)),
    ('configured variants', (SELECT count(*) FROM market.variants),
        (SELECT count(*) FROM variant_map m JOIN public.product_variant v ON v.id=m.target_id)),
    ('configured variant base cents', (SELECT coalesce(sum(unit_price),0) FROM market.variants),
        (SELECT coalesce(sum(d.amount*100),0) FROM variant_map m JOIN public.price d ON d.id='price_' || m.target_id)),
    ('variant supplemental prices', (SELECT count(*) FROM market.variant_prices),
        (SELECT count(*) FROM public.price WHERE starts_with(id,'price_vbatch_'))),
    ('variant supplemental cents', (SELECT coalesce(sum(amount),0) FROM market.variant_prices),
        (SELECT coalesce(sum(amount*100),0) FROM public.price WHERE starts_with(id,'price_vbatch_'))),
    ('stock locations', (SELECT count(*) FROM market.locations),
        (SELECT count(*) FROM location_map m JOIN public.stock_location s ON s.id=m.target_id)),
    ('stock location addresses', (SELECT count(address) FROM market.locations),
        (SELECT count(s.address_id) FROM location_map m JOIN public.stock_location s ON s.id=m.target_id)),
    ('warehouse levels', (SELECT count(*) FROM market.stock_levels),
        (SELECT count(*) FROM level_map m JOIN public.inventory_level s ON s.id=m.target_id)),
    ('warehouse available units', (SELECT coalesce(sum(available),0) FROM market.stock_levels),
        (SELECT coalesce(sum(s.stocked_quantity-s.reserved_quantity),0)
         FROM level_map m JOIN public.inventory_level s ON s.id=m.target_id)),
    ('warehouse incoming units', (SELECT coalesce(sum(incoming),0) FROM market.stock_levels),
        (SELECT coalesce(sum(s.incoming_quantity),0) FROM level_map m JOIN public.inventory_level s ON s.id=m.target_id)),
    ('historical warehouse units', (SELECT coalesce(sum(quantity),0) FROM historical_warehouse_stock),
        (SELECT coalesce(sum(s.consumed),0) FROM public."order" o
         CROSS JOIN LATERAL shop.order_stock(o) s JOIN level_map l ON l.target_id=s.level_id)),
    ('sale lists', (SELECT count(*) FROM market.pricelists),
        (SELECT count(*) FROM list_map m JOIN public.price_list d ON d.id=m.target_id)),
    ('sale prices', (SELECT count(*) FROM market.quantity_prices),
        (SELECT count(*) FROM list_map m JOIN public.price d ON d.price_list_id=m.target_id)),
    ('sale price cents', (SELECT coalesce(sum(amount),0) FROM market.quantity_prices),
        (SELECT coalesce(sum(d.amount*100),0) FROM list_map m JOIN public.price d ON d.price_list_id=m.target_id)),
    ('coupon rules', (SELECT count(*) FROM market.price_rules),
        (SELECT count(*) FROM coupon_map m JOIN public.promotion d ON d.id=m.target_id)),
    ('taxonomy entries', (SELECT count(*) FROM market.taxonomy),
        (SELECT count(*) FROM taxonomy_map m JOIN (
            SELECT id FROM public.product_category UNION ALL SELECT id FROM public.product_collection
            UNION ALL SELECT id FROM public.product_tag UNION ALL SELECT id FROM public.product_type
        ) d ON d.id=m.target_id)),
    ('taxonomy links', (SELECT count(*) FROM market.catalog_links),
        (SELECT count(*) FROM (
            SELECT product_id FROM public.product_category_product
            UNION ALL SELECT product_id FROM public.product_tags
            UNION ALL SELECT id FROM public.product WHERE collection_id IS NOT NULL
            UNION ALL SELECT id FROM public.product WHERE type_id IS NOT NULL
        ) l JOIN product_map m ON l.product_id=m.target_id)),
    ('customers', (SELECT count(*) FROM market.customers),
        (SELECT count(*) FROM customer_map m JOIN public.customer c ON c.id=m.target_id)),
    ('addresses', (SELECT count(*) FROM market.addresses),
        (SELECT count(*) FROM public.customer_address a JOIN customer_map c ON c.target_id=a.customer_id)),
    ('groups', (SELECT count(*) FROM market.groups),
        (SELECT count(*) FROM market.groups s JOIN public.customer_group g ON g.id=shop.pid(s.tenant,s.id))),
    ('group memberships', (SELECT count(*) FROM market.group_members),
        (SELECT count(*) FROM public.customer_group_customer l JOIN customer_map c ON c.target_id=l.customer_id)),
    ('carts', (SELECT count(*) FROM market.carts), (SELECT count(*) FROM public.cart)),
    ('cart lines', (SELECT count(*) FROM market.lines), (SELECT count(*) FROM public.cart_line_item)),
    ('cart units', (SELECT coalesce(sum(quantity),0) FROM market.lines),
        (SELECT coalesce(sum(quantity),0) FROM public.cart_line_item)),
    ('orders', (SELECT count(*) FROM market.orders), (SELECT count(*) FROM public."order")),
    ('order lines', (SELECT count(*) FROM order_lines), (SELECT count(*) FROM public.order_item)),
    ('order cents', (SELECT coalesce(sum((quote->>'total')::numeric),0) FROM market.orders),
        (SELECT coalesce(sum((totals->>'current_order_total')::numeric * 100),0) FROM public.order_summary)),
    ('order discount cents', (SELECT coalesce(sum((quote->>'discount')::numeric),0) FROM market.orders),
        (SELECT coalesce(sum(a.amount*100),0) FROM public.order_line_item_adjustment a)),
    ('order recorded line savings cents', (SELECT coalesce(sum(discount::numeric),0) FROM order_lines),
        (SELECT coalesce(sum(s.amount::numeric),0) FROM public."order" o
         CROSS JOIN LATERAL jsonb_each_text(o.metadata->'legacy_line_discounts') s(line_id,amount))),
    ('fulfillments', (SELECT count(*) FROM market.orders WHERE status IN ('shipped','delivered')),
        (SELECT count(*) FROM public.order_fulfillment)),
    ('collections', (SELECT count(*) FROM market.payment_collections), (SELECT count(*) FROM public.payment_collection)),
    ('collection cents', (SELECT coalesce(sum(amount),0) FROM market.payment_collections),
        (SELECT coalesce(sum(amount*100),0) FROM public.payment_collection)),
    ('sessions', (SELECT count(*) FROM market.payment_sessions), (SELECT count(*) FROM public.payment_session)),
    ('captures', (SELECT count(*) FROM market.payment_captures), (SELECT count(*) FROM public.capture)),
    ('captured cents', (SELECT coalesce(sum(amount),0) FROM market.payment_captures),
        (SELECT coalesce(sum(amount*100),0) FROM public.capture)),
    ('refunds', (SELECT count(*) FROM market.refunds), (SELECT count(*) FROM public.refund)),
    ('refunded cents', (SELECT coalesce(sum(amount),0) FROM market.refunds),
        (SELECT coalesce(sum(amount*100),0) FROM public.refund)),
    ('net settlement cents',
        (SELECT coalesce(sum(amount),0) FROM market.payment_captures)
            - (SELECT coalesce(sum(amount),0) FROM market.refunds),
        (SELECT coalesce(sum(amount*100),0) FROM public.order_transaction))
) totals(subject,source_amount,target_amount);

SELECT * FROM reconciliation ORDER BY subject;

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.stock_levels l JOIN level_map m USING (tenant,id)
    LEFT JOIN public.inventory_level d ON d.id=m.target_id
    WHERE (d.inventory_item_id,d.location_id,d.stocked_quantity,d.reserved_quantity,d.incoming_quantity)
       IS DISTINCT FROM (m.inventory_id,m.location_id,l.available,0::numeric,l.incoming)
) AND NOT EXISTS (
    SELECT FROM market.products p JOIN product_map m USING (tenant,id)
    LEFT JOIN public.inventory_level d ON d.id='ilevel_' || m.target_id
    WHERE (d.stocked_quantity,d.reserved_quantity,d.incoming_quantity)
       IS DISTINCT FROM (p.stock::numeric,0::numeric,0::numeric)
) AND NOT EXISTS (
    SELECT FROM market.variant_inventory i
    JOIN variant_map v ON v.tenant=i.tenant AND v.id=i.variant_id
    JOIN product_map p ON p.tenant=i.tenant AND p.id=i.inventory_item_id
    LEFT JOIN public.product_variant_inventory_item d
        ON d.variant_id=v.target_id AND d.inventory_item_id='iitem_' || p.target_id
    WHERE d.required_quantity IS DISTINCT FROM i.required_quantity
), 'Commerce import inventory mapping differs from the source ledger');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM historical_order_stock h JOIN public."order" o ON o.id=h.order_id
    LEFT JOIN LATERAL shop.order_stock(o) d
        ON d.line_id=h.line_id AND d.item_id=h.item_id AND d.level_id=h.level_id
    WHERE d.required IS DISTINCT FROM h.quantity OR d.consumed IS DISTINCT FROM h.quantity
) AND NOT EXISTS (
    SELECT FROM historical_discounts h LEFT JOIN public.order_line_item_adjustment a ON a.item_id='line_' || h.line_id
    WHERE coalesce(a.amount,0)*100 <> h.amount
), 'Commerce import order inventory or line discounts differ from the historical mapping');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.price_rules r JOIN coupon_map m USING (tenant,id)
    LEFT JOIN public.promotion p ON p.id=m.target_id
    LEFT JOIN public.promotion_application_method a ON a.promotion_id=p.id AND a.deleted_at IS NULL
    WHERE (p.code,p.status,p.created_at,p.updated_at,p.metadata #>> '{_bloodline,tenant}',
           (p.metadata #>> '{_bloodline,rate_bps}')::numeric,(p.metadata #>> '{_bloodline,minimum}')::numeric,
           (p.metadata #>> '{_bloodline,cap}')::numeric,a.type,a.target_type,a.value,
           p.is_automatic,p.is_tax_inclusive,p."limit",p.used)
       IS DISTINCT FROM (r.tenant || ':' || r.id,CASE WHEN r.active THEN 'active' ELSE 'inactive' END,
                         r.created_at,r.updated_at,r.tenant,r.rate_bps::numeric,r.minimum::numeric,r.cap::numeric,
                         'percentage','order',r.rate_bps/100.0,false,false,NULL::integer,0)
), 'Commerce import coupon rules differ from the source');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM reconciliation WHERE source_amount IS DISTINCT FROM target_amount
), 'Commerce import reconciliation failed');

INSERT INTO commerce_import.run
SELECT transaction_timestamp(),
    (SELECT jsonb_object_agg(source_table,jsonb_build_object('rows',rows,'handling',handling))
     FROM source_counts),
    (SELECT jsonb_object_agg(subject,jsonb_build_object('source',source_amount,'target',target_amount))
     FROM reconciliation);

CREATE TABLE commerce_import.warehouse_allocations AS
SELECT tenant,order_id,line_id,stock_level_id,quantity,source,evidence_ref
FROM historical_warehouse_stock;

CREATE TABLE commerce_import.inventory_requirements AS
SELECT tenant,order_id,line_id,inventory_source,inventory_item_id,units_per_item,evidence_ref
FROM pg_temp.migration_inventory_requirements;

CREATE TABLE commerce_import.id_map (
    source_table text NOT NULL,
    tenant text NOT NULL,
    source_id text NOT NULL,
    target_id text NOT NULL,
    PRIMARY KEY (source_table,tenant,source_id),
    UNIQUE (source_table,target_id)
);

INSERT INTO commerce_import.id_map
SELECT 'products',tenant,id,target_id FROM product_map
UNION ALL SELECT 'variants',tenant,id,target_id FROM variant_map
UNION ALL SELECT 'locations',tenant,id,target_id FROM location_map
UNION ALL SELECT 'stock_levels',tenant,id,target_id FROM level_map
UNION ALL SELECT 'pricelists',tenant,id,target_id FROM list_map
UNION ALL SELECT 'price_rules',tenant,id,target_id FROM coupon_map
UNION ALL SELECT 'taxonomy',tenant,id,target_id FROM taxonomy_map
UNION ALL SELECT 'customers',tenant,subject,target_id FROM customer_map
UNION ALL SELECT 'addresses',tenant,id,shop.pid(tenant,id) FROM market.addresses
UNION ALL SELECT 'groups',tenant,id,shop.pid(tenant,id) FROM market.groups
UNION ALL SELECT 'carts',tenant,id,id FROM market.carts
UNION ALL SELECT 'lines',tenant,id,shop.pid(tenant,id) FROM market.lines
UNION ALL SELECT 'orders',tenant,id,id FROM market.orders
UNION ALL SELECT 'payment_collections',tenant,id,id FROM imported_collections
UNION ALL SELECT 'payment_sessions',tenant,id,id FROM market.payment_sessions
UNION ALL SELECT 'payment_captures',tenant,id,shop.pid(tenant,id) FROM market.payment_captures
UNION ALL SELECT 'refunds',tenant,id,shop.pid(tenant,id) FROM market.refunds;
