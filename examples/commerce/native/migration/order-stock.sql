-- Placed orders retain their warehouse holds. For configured lines without
-- holds, require reviewed purchase-time requirements. Catalog links can change.
\ir inventory-evidence.sql

CREATE TEMP VIEW historical_inventory_lines AS
SELECT l.tenant,l.cart_id AS order_id,l.source_line_id AS line_id,
    l.product_id,l.external_id,l.variant_key,l.quantity::numeric AS quantity,o.status
FROM historical_cart_lines l JOIN market.orders o ON o.tenant=l.tenant AND o.id=l.cart_id;

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM pg_temp.migration_inventory_requirements r
    LEFT JOIN historical_inventory_lines l USING (tenant,order_id,line_id)
    LEFT JOIN product_map p ON p.tenant=r.tenant AND p.id=r.inventory_item_id
    WHERE l.variant_key IS NULL OR p.id IS NULL
       OR (r.inventory_source='counter' AND r.inventory_item_id<>l.external_id)
       OR (r.inventory_source='warehouse' AND l.status='placed')
) AND NOT EXISTS (
    SELECT FROM pg_temp.migration_inventory_requirements
    GROUP BY tenant,order_id,line_id HAVING count(DISTINCT inventory_source)>1
), 'Purchase-time inventory requirements must identify a configured order line and its original counter or warehouse components');

CREATE TEMP VIEW historical_component_demands AS
SELECT r.tenant,r.order_id,r.line_id,r.inventory_item_id AS item_id,l.quantity*r.units_per_item AS quantity
FROM pg_temp.migration_inventory_requirements r
JOIN historical_inventory_lines l USING (tenant,order_id,line_id)
WHERE r.inventory_source='warehouse';

CREATE TEMP TABLE historical_warehouse_stock ON COMMIT DROP AS
SELECT h.tenant,h.cart_id AS order_id,h.line_id,l.id AS stock_level_id,
    h.quantity,'checkout_holds'::text AS source,h.id AS evidence_ref
FROM market.checkout_holds h
LEFT JOIN market.stock_levels l ON l.tenant=h.tenant AND l.product=h.product_id AND l.location=h.location_id
UNION ALL
SELECT tenant,order_id,line_id,stock_level_id,quantity,'operator evidence',evidence_ref
FROM pg_temp.migration_inventory_evidence;

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM historical_warehouse_stock a
    LEFT JOIN market.stock_levels s ON s.tenant=a.tenant AND s.id=a.stock_level_id
    LEFT JOIN historical_inventory_lines l ON l.tenant=a.tenant AND l.order_id=a.order_id AND l.line_id=a.line_id
    WHERE s.id IS NULL OR l.variant_key IS NULL
       OR (a.source='checkout_holds' AND (l.status<>'placed' OR EXISTS (
           SELECT FROM pg_temp.migration_inventory_requirements r
           WHERE r.tenant=a.tenant AND r.order_id=a.order_id AND r.line_id=a.line_id
       )))
       OR (a.source='operator evidence' AND (l.status NOT IN ('shipped','delivered','cancelled') OR NOT EXISTS (
           SELECT FROM historical_component_demands d
           WHERE d.tenant=a.tenant AND d.order_id=a.order_id AND d.line_id=a.line_id AND d.item_id=s.product
       )))
), 'Historical warehouse allocations must match the order status, tenant, line, component and stock level');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM historical_inventory_lines l WHERE l.variant_key IS NOT NULL
      AND NOT EXISTS (SELECT FROM pg_temp.migration_inventory_requirements r
          WHERE r.tenant=l.tenant AND r.order_id=l.order_id AND r.line_id=l.line_id)
      AND NOT EXISTS (SELECT FROM historical_warehouse_stock a
          WHERE a.tenant=l.tenant AND a.order_id=l.order_id AND a.line_id=l.line_id AND a.source='checkout_holds')
), 'Historical configured orders require purchase-time inventory requirements or retained checkout holds');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM historical_component_demands d
    LEFT JOIN market.stock_levels l ON l.tenant=d.tenant AND l.product=d.item_id
    LEFT JOIN historical_warehouse_stock a ON a.tenant=d.tenant AND a.order_id=d.order_id
        AND a.line_id=d.line_id AND a.stock_level_id=l.id
    GROUP BY d.tenant,d.order_id,d.line_id,d.item_id,d.quantity
    HAVING sum(a.quantity) IS DISTINCT FROM d.quantity
), 'Historical configured orders with explicit inventory components require the original warehouse allocation for every unit');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.stock_levels l
    LEFT JOIN historical_warehouse_stock a
        ON a.tenant=l.tenant AND a.stock_level_id=l.id AND a.source='checkout_holds'
    GROUP BY l.tenant,l.id,l.checkout_reserved
    HAVING coalesce(sum(a.quantity),0) <> l.checkout_reserved
), 'Warehouse checkout holds do not reconcile to the reserved balances');

-- Warehouse available quantities already exclude allocated units. Record
-- their consumption for subsequent native stock restoration without debiting
-- the imported balances a second time.
CREATE TEMP TABLE historical_order_stock ON COMMIT DROP AS
SELECT l.tenant,l.order_id,'line_' || shop.pid(l.tenant,l.line_id) AS line_id,
    'iitem_' || l.product_id AS item_id,'ilevel_' || l.product_id AS level_id,
    'loc_' || l.tenant AS location_id,l.quantity
FROM historical_inventory_lines l
WHERE l.variant_key IS NULL OR EXISTS (
    SELECT FROM pg_temp.migration_inventory_requirements r
    WHERE r.tenant=l.tenant AND r.order_id=l.order_id AND r.line_id=l.line_id AND r.inventory_source='counter'
)
UNION ALL
SELECT a.tenant,a.order_id,'line_' || shop.pid(a.tenant,a.line_id),
    l.inventory_id,l.target_id,l.location_id,a.quantity
FROM historical_warehouse_stock a
JOIN level_map l ON l.tenant=a.tenant AND l.id=a.stock_level_id;

ALTER TABLE historical_order_stock ADD PRIMARY KEY (tenant,order_id,line_id,item_id,level_id);
