SELECT pg_temp.require(:'inventory_disjoint'::boolean OR NOT EXISTS (
    SELECT FROM market.stock_levels l JOIN market.products p ON p.tenant=l.tenant AND p.id=l.product
    WHERE p.stock > 0 AND l.available > 0
), 'A product has counter and warehouse stock. Verify disjoint physical balances and set inventory_disjoint=true.');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.locations l
    WHERE l.id COLLATE "C" !~ '^[a-z0-9_-]{1,64}$' OR l.id IN ('-','_')
       OR l.address IS NOT NULL AND NOT shop.catalog_location_address(l.address-'id')
) AND NOT EXISTS (
    SELECT FROM market.stock_levels l WHERE l.available < 0 OR l.reserved <> l.checkout_reserved
       OR l.id COLLATE "C" !~ '^[a-z0-9_-]{1,64}$' OR l.id IN ('-','_')
), 'Unsupported stock location, level identifier or unreconciled inventory reservations');

CREATE TEMP TABLE location_map ON COMMIT DROP AS
SELECT tenant,id,shop.catalog_location_key(tenant,id) AS target_id FROM market.locations;
ALTER TABLE location_map ADD PRIMARY KEY (tenant,id), ADD UNIQUE (target_id);

-- Named shelves and the product counter are separate ledgers. The native
-- checkout location must remain distinct from every imported shelf.
SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM location_map l JOIN product_map p ON l.target_id='loc_' || p.tenant
), 'A legacy shelf conflicts with a native checkout location');

INSERT INTO public.stock_location_address (id,address_1,address_2,company,city,country_code,
    phone,province,postal_code,metadata,created_at,updated_at)
SELECT shop.pid(tenant,address->>'id'),address->>'address_1',address->>'address_2',address->>'company',
    address->>'city',address->>'country_code',address->>'phone',address->>'province',
    address->>'postal_code',address->'metadata',created_at,created_at
FROM market.locations WHERE address IS NOT NULL;

INSERT INTO public.stock_location (id,name,address_id,metadata,created_at,updated_at)
SELECT m.target_id,l.name,shop.pid(l.tenant,l.address->>'id'),
    jsonb_build_object('tenant',l.tenant,'external_id',l.id,'location_country',l.country,
        'location_metadata',l.metadata),l.created_at,l.created_at
FROM market.locations l JOIN location_map m USING (tenant,id);

CREATE TEMP TABLE level_map ON COMMIT DROP AS
SELECT l.tenant,l.id,'mglevel_' || md5(jsonb_build_array(l.tenant,l.id)::text) AS target_id,
    'iitem_' || p.target_id AS inventory_id,s.target_id AS location_id
FROM market.stock_levels l
JOIN product_map p ON p.tenant=l.tenant AND p.id=l.product
JOIN location_map s ON s.tenant=l.tenant AND s.id=l.location;
ALTER TABLE level_map ADD PRIMARY KEY (tenant,id), ADD UNIQUE (target_id);

INSERT INTO public.inventory_level (id,inventory_item_id,location_id,stocked_quantity,reserved_quantity,
    incoming_quantity,raw_stocked_quantity,raw_reserved_quantity,raw_incoming_quantity,
    metadata,created_at,updated_at)
SELECT m.target_id,m.inventory_id,m.location_id,l.available,0,l.incoming,
    shop.raw(l.available),shop.raw(0),shop.raw(l.incoming),
    jsonb_build_object('catalog_level_id',l.id),l.created_at,l.created_at
FROM market.stock_levels l JOIN level_map m USING (tenant,id);
