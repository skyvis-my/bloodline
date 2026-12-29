SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.carts c
    LEFT JOIN market.orders o ON o.tenant=c.tenant AND o.id=c.id
    WHERE c.completed <> (o.id IS NOT NULL) OR c.version = 9223372036854775807
       OR c.id COLLATE "C" !~ '^cart_[0-9a-f]{32}$'
       OR c.region_id IS NOT NULL OR c.sales_channel_id IS NOT NULL OR c.store_key IS NOT NULL
       OR (c.customer_subject IS NOT NULL AND NOT EXISTS (
           SELECT FROM customer_map m WHERE m.tenant=c.tenant AND m.subject=c.customer_subject))
       OR (o.id IS NOT NULL AND o.subject <> c.subject)
), 'Unsupported cart identifier, version, scope, region, customer reference or order ownership');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.orders o
    WHERE o.currency <> 'usd' OR o.quote->>'currency' IS DISTINCT FROM o.currency
       OR jsonb_typeof(o.items) IS DISTINCT FROM 'array'
       OR jsonb_typeof(o.quote) IS DISTINCT FROM 'object'
       OR jsonb_typeof(o.details) IS DISTINCT FROM 'object'
       OR jsonb_typeof(o.metadata) IS DISTINCT FROM 'object'
       OR o.archived_at IS NOT NULL
       OR coalesce(o.quote->>'delivery','') = ''
       OR EXISTS (
           SELECT FROM unnest(ARRAY['subtotal','discount','tax','shipping','total']) fields(key)
           WHERE jsonb_typeof(o.quote->fields.key) IS DISTINCT FROM 'number'
              OR (o.quote->>fields.key COLLATE "C" ~ '^[0-9]{1,18}$') IS NOT TRUE)
), 'Unsupported order currency, document, archive state or quote amounts');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.orders o
    WHERE (o.quote->>'total')::numeric <> (o.quote->>'subtotal')::numeric
        - (o.quote->>'discount')::numeric + (o.quote->>'tax')::numeric + (o.quote->>'shipping')::numeric
       OR (o.quote->>'discount')::numeric > (o.quote->>'subtotal')::numeric
       OR ((o.quote->>'tax')::numeric > 0
           AND (o.quote->>'discount')::numeric = (o.quote->>'subtotal')::numeric)
), 'Order quote is financially inconsistent');

CREATE TEMP TABLE order_lines ON COMMIT DROP AS
SELECT o.tenant,o.id AS cart_id,p.target_id AS product_id,
    item->>'product_id' AS external_id,item->>'title' AS title,
    item->>'variant_id' AS variant_key, v.target_id AS variant_id,
    item->>'id' AS line_key,item->>'subtitle' AS subtitle,
    item->'quantity' AS quantity,item->'unit_price' AS unit_price,
    coalesce(item->'discount','0') AS discount,
    coalesce(item->'metadata','{}') AS metadata,item
FROM market.orders o
CROSS JOIN LATERAL jsonb_array_elements(o.items) item
LEFT JOIN product_map p ON p.tenant=o.tenant AND p.id=item->>'product_id'
LEFT JOIN variant_map v ON v.tenant=o.tenant AND v.id=item->>'variant_id'
    AND v.target_product=p.target_id;

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM order_lines
    WHERE product_id IS NULL OR coalesce(title,'')=''
       OR item - ARRAY['product_id','title','quantity','unit_price','metadata','variant_id','id','subtitle','discount'] <> '{}'
       OR (item ?| ARRAY['variant_id','id','subtitle'] AND (
           variant_id IS NULL OR jsonb_typeof(item->'variant_id') IS DISTINCT FROM 'string'
           OR jsonb_typeof(item->'id') IS DISTINCT FROM 'string' OR coalesce(line_key,'')=''
           OR jsonb_typeof(item->'subtitle') IS DISTINCT FROM 'string' OR coalesce(subtitle,'')=''))
       OR jsonb_typeof(quantity) <> 'number' OR quantity IS NULL
       OR quantity::text COLLATE "C" !~ '^[1-9][0-9]?$'
       OR jsonb_typeof(unit_price) <> 'number' OR unit_price IS NULL
       OR unit_price::text COLLATE "C" !~ '^[0-9]{1,18}$'
       OR jsonb_typeof(discount) <> 'number'
       OR discount::text COLLATE "C" !~ '^[0-9]{1,18}$'
       OR jsonb_typeof(metadata) <> 'object'
), 'Unsupported historical item, variant, discount or price');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM order_lines WHERE discount::numeric > quantity::numeric * unit_price::numeric
), 'Historical line discount exceeds the order line value');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.orders o
    LEFT JOIN order_lines i ON i.tenant=o.tenant AND i.cart_id=o.id
    GROUP BY o.tenant,o.id,o.quote
    HAVING count(i.cart_id) = 0 OR sum(quantity::numeric * unit_price::numeric)
        <> (o.quote->>'subtotal')::numeric
), 'Order item subtotal does not reconcile to quote');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.orders o JOIN order_lines i ON i.tenant=o.tenant AND i.cart_id=o.id
    GROUP BY o.tenant,o.id,o.quote
    HAVING sum(i.discount::numeric) > (o.quote->>'discount')::numeric
), 'Historical line discounts do not reconcile to the order quote');

CREATE TEMP VIEW historical_cart_lines AS
SELECT l.id AS source_line_id,i.*
FROM order_lines i
JOIN market.lines l ON l.tenant=i.tenant AND l.cart_id=i.cart_id
    AND l.product_id=i.external_id AND l.metadata=i.metadata AND l.quantity=i.quantity::numeric
    AND l.variant_id IS NOT DISTINCT FROM i.variant_key
    AND (i.line_key IS NULL OR i.line_key=l.id);

SELECT pg_temp.require(
    (SELECT count(*) FROM historical_cart_lines) = (SELECT count(*) FROM order_lines)
    AND NOT EXISTS (
        SELECT FROM market.lines l JOIN market.orders o ON o.tenant=l.tenant AND o.id=l.cart_id
        LEFT JOIN historical_cart_lines i ON i.tenant=l.tenant AND i.source_line_id=l.id
        GROUP BY l.tenant,l.id HAVING count(i.source_line_id) <> 1
    ), 'Historical order lines do not match the completed cart');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM historical_cart_lines l JOIN market.carts c ON c.tenant=l.tenant AND c.id=l.cart_id
    WHERE c.price_snapshot IS NOT NULL AND (
        (c.price_snapshot->l.source_line_id)->0 IS DISTINCT FROM l.quantity
        OR (c.price_snapshot->l.source_line_id)->1 IS DISTINCT FROM l.unit_price
        OR (c.price_snapshot->l.source_line_id)->2 IS DISTINCT FROM l.discount
    )
), 'Historical order price or line discount disagrees with the completed cart price snapshot');

-- Preserve exact line-specific savings. Only the unallocated order discount
-- is spread over the remaining merchandise value.
CREATE TEMP TABLE historical_discounts ON COMMIT DROP AS
WITH lines AS (
    SELECT l.tenant,l.cart_id,shop.pid(l.tenant,l.source_line_id) AS line_id,
        l.discount::numeric AS legacy_discount,
        l.quantity::numeric*l.unit_price::numeric-l.discount::numeric AS amount,
        (o.quote->>'discount')::numeric AS total_discount
    FROM historical_cart_lines l JOIN market.orders o ON o.tenant=l.tenant AND o.id=l.cart_id
), budgets AS (
    SELECT l.*, sum(legacy_discount) OVER orders AS recorded,
        sum(amount) OVER orders AS basis,
        sum(amount) OVER (PARTITION BY tenant,cart_id ORDER BY line_id COLLATE "C") AS running
    FROM lines l WINDOW orders AS (PARTITION BY tenant,cart_id)
), shares AS (
    SELECT b.*, coalesce(round((total_discount-recorded)*running/nullif(basis,0)),0) AS share
    FROM budgets b WHERE recorded > 0
)
SELECT tenant,cart_id,line_id,legacy_discount,
    legacy_discount + share - lag(share,1,0::numeric)
        OVER (PARTITION BY tenant,cart_id ORDER BY line_id COLLATE "C") AS amount
FROM shares;

ALTER TABLE historical_discounts ADD PRIMARY KEY (tenant,cart_id,line_id);

\ir order-stock.sql

CREATE TEMP TABLE order_times ON COMMIT DROP AS
SELECT o.tenant,o.id,coalesce(e.placed,o.completed_at,transaction_timestamp()) AS placed,
    e.shipped,e.delivered,e.cancelled,
    coalesce(o.updated_at,e.last_changed,e.placed,o.completed_at,transaction_timestamp()) AS updated
FROM market.orders o
LEFT JOIN LATERAL (
    SELECT min(created_at) FILTER (WHERE kind='order.placed') AS placed,
        min(created_at) FILTER (WHERE kind='order.shipped') AS shipped,
        min(created_at) FILTER (WHERE kind='order.delivered') AS delivered,
        min(created_at) FILTER (WHERE kind='order.cancelled') AS cancelled,
        max(created_at) FILTER (WHERE kind IN ('order.placed','order.shipped','order.delivered','order.cancelled')) AS last_changed
    FROM market.outbox WHERE tenant=o.tenant AND order_id=o.id
) e ON true;

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.orders o JOIN order_times t USING (tenant,id)
    WHERE (o.status IN ('shipped','delivered')) <> (t.shipped IS NOT NULL)
       OR (o.status='delivered') <> (t.delivered IS NOT NULL)
       OR (o.status='cancelled') <> (t.cancelled IS NOT NULL)
       OR t.placed > least(t.shipped,t.delivered,t.cancelled) OR t.delivered < t.shipped
), 'Historical fulfillment or cancellation timestamps do not match order status');

CREATE TEMP TABLE contacts ON COMMIT DROP AS
SELECT 'cart' AS target,c.id, 'ship' AS kind,c.shipping_address AS address FROM market.carts c
WHERE c.shipping_address IS NOT NULL
UNION ALL
SELECT 'order',o.id,'ship',coalesce(o.shipping_address,c.shipping_address)
FROM market.orders o JOIN market.carts c USING(tenant,id)
WHERE coalesce(o.shipping_address,c.shipping_address) IS NOT NULL
UNION ALL
SELECT 'order',o.id,'bill',o.billing_address FROM market.orders o
WHERE o.billing_address IS NOT NULL;

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM contacts
    WHERE jsonb_typeof(address) IS DISTINCT FROM 'object'
       OR address - ARRAY['company','first_name','last_name','address_1','address_2','city',
             'country_code','province','postal_code','phone','metadata','country','address',
             'line1','line2','state','postal'] <> '{}'
       OR (address ?& ARRAY['country','country_code'] AND address->'country' IS DISTINCT FROM address->'country_code')
       OR (address ?& ARRAY['address_1','line1'] AND address->'address_1' IS DISTINCT FROM address->'line1')
       OR (address ?& ARRAY['address_1','address'] AND address->'address_1' IS DISTINCT FROM address->'address')
       OR (address ?& ARRAY['line1','address'] AND address->'line1' IS DISTINCT FROM address->'address')
       OR (address ?& ARRAY['address_2','line2'] AND address->'address_2' IS DISTINCT FROM address->'line2')
       OR (address ?& ARRAY['province','state'] AND address->'province' IS DISTINCT FROM address->'state')
       OR (address ?& ARRAY['postal_code','postal'] AND address->'postal_code' IS DISTINCT FROM address->'postal')
), 'Unsupported embedded contact address fields');

CREATE TEMP VIEW contact_rows AS
SELECT target, id, kind, 'mgaddr_' || kind || '_' || id AS address_id,
    address->>'company' AS company, address->>'first_name' AS first_name, address->>'last_name' AS last_name,
    coalesce(address->>'address_1',address->>'line1',address->>'address') AS address_1,
    coalesce(address->>'address_2',address->>'line2') AS address_2, address->>'city' AS city,
    coalesce(address->>'country_code',address->>'country') AS country_code,
    coalesce(address->>'province',address->>'state') AS province,
    coalesce(address->>'postal_code',address->>'postal') AS postal_code,
    address->>'phone' AS phone,address->'metadata' AS metadata
FROM contacts;

INSERT INTO public.cart_address (id,company,first_name,last_name,address_1,address_2,city,country_code,
    province,postal_code,phone,metadata)
SELECT address_id,company,first_name,last_name,address_1,address_2,city,country_code,province,
    postal_code,phone,metadata FROM contact_rows WHERE target='cart';

INSERT INTO public.order_address (id,company,first_name,last_name,address_1,address_2,city,country_code,
    province,postal_code,phone,metadata)
SELECT address_id,company,first_name,last_name,address_1,address_2,city,country_code,province,
    postal_code,phone,metadata FROM contact_rows WHERE target='order';

INSERT INTO public.cart (id,customer_id,email,currency_code,shipping_address_id,metadata,
    created_at,updated_at,completed_at)
SELECT c.id,customer.target_id,c.email,'usd',address.address_id,
    jsonb_build_object('tenant',c.tenant,'subject',c.subject,
        'version',c.version + CASE WHEN NOT c.completed AND c.quote IS NOT NULL THEN 1 ELSE 0 END,
        'quote',CASE WHEN c.completed THEN o.quote END,'details',c.details),
    coalesce(t.placed,transaction_timestamp()),coalesce(t.updated,transaction_timestamp()),
    CASE WHEN c.completed THEN coalesce(o.completed_at,t.placed) END
FROM market.carts c
LEFT JOIN customer_map customer ON customer.tenant=c.tenant AND customer.subject=c.customer_subject
LEFT JOIN market.orders o ON o.tenant=c.tenant AND o.id=c.id
LEFT JOIN order_times t ON t.tenant=c.tenant AND t.id=c.id
LEFT JOIN contact_rows address ON address.target='cart' AND address.id=c.id AND address.kind='ship';

INSERT INTO public.cart_line_item (id,cart_id,title,product_id,product_title,variant_id,variant_sku,
    subtitle,variant_title,variant_option_values,quantity,unit_price,raw_unit_price,metadata,requires_shipping)
SELECT shop.pid(l.tenant,l.id),l.cart_id,coalesce(i.title,v.title,p.title),m.target_id,coalesce(i.title,p.title),
    coalesce(selected.target_id,'variant_' || m.target_id),coalesce(v.sku,m.target_id),
    i.subtitle,coalesce(i.subtitle,v.title),CASE WHEN i.source_line_id IS NULL THEN v.options END,
    l.quantity,amount.value,shop.raw(amount.value),l.metadata,p.requires_shipping
FROM market.lines l
JOIN product_map m ON m.tenant=l.tenant AND m.id=l.product_id
JOIN market.products p ON p.tenant=l.tenant AND p.id=l.product_id
LEFT JOIN variant_map selected ON selected.tenant=l.tenant AND selected.id=l.variant_id
LEFT JOIN market.variants v ON v.tenant=selected.tenant AND v.id=selected.id
LEFT JOIN historical_cart_lines i ON i.tenant=l.tenant AND i.source_line_id=l.id
CROSS JOIN LATERAL (SELECT coalesce(i.unit_price::numeric,v.unit_price,p.unit_price) / 100 AS value) amount;

INSERT INTO public."order" (id,display_id,customer_id,email,currency_code,locale,status,
    shipping_address_id,billing_address_id,metadata,created_at,updated_at,canceled_at)
SELECT o.id,row_number() OVER (ORDER BY t.placed,o.tenant,o.id),c.customer_id,coalesce(o.email,c.email),
    o.currency,o.locale,
    (CASE o.status WHEN 'delivered' THEN 'completed' WHEN 'cancelled' THEN 'canceled' ELSE 'pending' END)::public.order_status_enum,
    shipping.address_id,billing.address_id,
    jsonb_build_object('tenant',o.tenant,'subject',o.subject,'version',(c.metadata->>'version')::bigint-1,
        'status',o.status,'quote',o.quote,'details',o.details,'legacy_metadata',o.metadata,'legacy_payment',o.payment,
        'checkout_inventory',stock.document) ||
    CASE WHEN discounts.total IS NULL THEN '{}'::jsonb ELSE jsonb_build_object(
        'pricing_line_discounts',discounts.total,'legacy_line_discounts',coalesce(discounts.recorded,'{}'::jsonb))
    END,
    t.placed,t.updated,t.cancelled
FROM market.orders o
JOIN order_times t USING(tenant,id)
JOIN public.cart c ON c.id=o.id
LEFT JOIN contact_rows shipping ON shipping.target='order' AND shipping.id=o.id AND shipping.kind='ship'
LEFT JOIN contact_rows billing ON billing.target='order' AND billing.id=o.id AND billing.kind='bill'
CROSS JOIN LATERAL (
    SELECT jsonb_object_agg(d.line_id,d.amount) AS total,
        jsonb_object_agg(d.line_id,d.legacy_discount) FILTER (WHERE d.legacy_discount > 0) AS recorded
    FROM historical_discounts d WHERE d.tenant=o.tenant AND d.cart_id=o.id
) discounts
CROSS JOIN LATERAL (
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'line_id',s.line_id,'item_id',s.item_id,'level_id',s.level_id,'location_id',s.location_id,
        'required',s.quantity,'consumed',s.quantity)
        ORDER BY s.line_id COLLATE "C",s.item_id COLLATE "C",s.level_id COLLATE "C"),'[]'::jsonb) AS document
    FROM historical_order_stock s WHERE s.tenant=o.tenant AND s.order_id=o.id
) stock;

INSERT INTO public.order_cart (id,order_id,cart_id)
SELECT 'mgoc_' || id,id,id FROM market.orders;

DO $$
DECLARE
    entry record;
BEGIN
    FOR entry IN SELECT o.*, t.shipped,t.delivered FROM market.orders o JOIN order_times t USING(tenant,id)
                 ORDER BY o.id LOOP
        PERFORM shop.order_items(entry.id);
        IF entry.status IN ('shipped','delivered') THEN
            PERFORM shop.ship(entry.id, 'shipped');
            IF entry.status='delivered' THEN
                PERFORM shop.ship(entry.id, 'delivered');
            END IF;
            UPDATE public.fulfillment
            SET shipped_at=entry.shipped,delivered_at=entry.delivered,
                created_at=entry.shipped,updated_at=coalesce(entry.delivered,entry.shipped)
            WHERE id='ful_' || entry.id;
        END IF;
    END LOOP;
    EXECUTE format('ALTER SEQUENCE public.order_display_id_seq RESTART WITH %s',
        (SELECT count(*) + 1 FROM market.orders));
END $$;
