CREATE TEMP TABLE product_map ON COMMIT DROP AS
SELECT tenant, id, shop.pid(tenant, id) AS target_id FROM market.products;
ALTER TABLE product_map ADD PRIMARY KEY (tenant, id), ADD UNIQUE (target_id);

INSERT INTO public.stock_location (id, name, metadata)
SELECT 'loc_' || tenant, tenant, jsonb_build_object('tenant',tenant)
FROM (SELECT DISTINCT tenant FROM market.products) tenants;

INSERT INTO public.fulfillment_provider (id)
SELECT 'manual_manual' WHERE NOT EXISTS (
    SELECT FROM public.fulfillment_provider WHERE id='manual_manual' AND deleted_at IS NULL
);

DO $$
DECLARE
    entry market.products;
    target text;
BEGIN
    FOR entry IN SELECT * FROM market.products ORDER BY tenant, id LOOP
        target := shop.pid(entry.tenant, entry.id);
        PERFORM shop.publish(entry.tenant, 'legacy-import', '',
            jsonb_build_object('id',entry.id,'title',entry.title,
                               'unit_price',entry.unit_price,'stock',entry.stock));
        UPDATE public.product
        SET status = entry.publication,
            metadata = entry.metadata || metadata || jsonb_strip_nulls(jsonb_build_object(
                'unit_of_measure', entry.unit_of_measure, 'requires_shipping', entry.requires_shipping))
        WHERE id = target;
        UPDATE public.product_variant SET manage_inventory = entry.manage_inventory
        WHERE id = 'variant_' || target;
        UPDATE public.inventory_item SET requires_shipping = entry.requires_shipping, unit_of_measure = entry.unit_of_measure
        WHERE id = 'iitem_' || target;
    END LOOP;
END $$;

CREATE TEMP TABLE taxonomy_map ON COMMIT DROP AS
SELECT tenant, id, shop.pid(tenant,id) AS target_id
FROM market.taxonomy;
ALTER TABLE taxonomy_map ADD PRIMARY KEY (tenant, id), ADD UNIQUE (target_id);

WITH RECURSIVE path AS (
    SELECT s.tenant, s.id, m.target_id AS mpath
    FROM market.taxonomy s JOIN taxonomy_map m USING (tenant,id)
    WHERE s.kind='category' AND s.parent_id IS NULL
    UNION ALL
    SELECT s.tenant, s.id, p.mpath || '.' || m.target_id
    FROM market.taxonomy s JOIN taxonomy_map m USING (tenant,id)
    JOIN path p ON p.tenant=s.tenant AND p.id=s.parent_id WHERE s.kind='category'
)
INSERT INTO public.product_category (id, name, description, handle, mpath, is_active, is_internal,
    rank, parent_category_id, created_at, updated_at, metadata, external_id)
SELECT m.target_id,s.name,coalesce(s.description,''),coalesce(s.handle,s.id),p.mpath,
    s.is_active,s.is_internal,s.rank,parent.target_id,s.created_at,s.updated_at,
    jsonb_build_object('tenant',s.tenant,'legacy_external_id',s.external_id) || coalesce(s.metadata,'{}'),s.id
FROM market.taxonomy s
JOIN taxonomy_map m USING(tenant,id)
JOIN path p USING(tenant,id)
LEFT JOIN taxonomy_map parent ON parent.tenant=s.tenant AND parent.id=s.parent_id;

INSERT INTO public.product_collection (id,title,handle,metadata,external_id,created_at,updated_at)
SELECT m.target_id,s.name,coalesce(s.handle,s.id),
    jsonb_build_object('tenant',s.tenant,'legacy_external_id',s.external_id) || coalesce(s.metadata,'{}'),
    s.id,s.created_at,s.updated_at
FROM market.taxonomy s JOIN taxonomy_map m USING(tenant,id) WHERE s.kind='collection';

INSERT INTO public.product_tag (id,value,metadata,external_id,created_at,updated_at)
SELECT m.target_id,s.name,jsonb_build_object('tenant',s.tenant,'legacy_external_id',s.external_id) || coalesce(s.metadata,'{}'),
    s.id,s.created_at,s.updated_at
FROM market.taxonomy s JOIN taxonomy_map m USING(tenant,id) WHERE s.kind='tag';

INSERT INTO public.product_type (id,value,metadata,external_id,created_at,updated_at)
SELECT m.target_id,s.name,jsonb_build_object('tenant',s.tenant,'legacy_external_id',s.external_id,
    'description',s.description) || coalesce(s.metadata,'{}'),s.id,s.created_at,s.updated_at
FROM market.taxonomy s JOIN taxonomy_map m USING(tenant,id) WHERE s.kind='type';

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.taxonomy
    WHERE metadata IS NOT NULL AND jsonb_typeof(metadata) <> 'object'
      OR metadata ?| ARRAY['tenant','subject','external_id','legacy_external_id','description']
      OR (kind <> 'category' AND is_internal)
), 'Unsupported taxonomy metadata or visibility');

SELECT pg_temp.require(NOT EXISTS (
    SELECT FROM market.catalog_links l
    JOIN market.taxonomy t ON t.tenant=l.tenant AND t.id=l.taxonomy_id
    WHERE l.kind <> t.kind
) AND NOT EXISTS (
    SELECT FROM market.catalog_links WHERE kind IN ('collection','type')
    GROUP BY tenant,product_id,kind HAVING count(*) > 1
), 'Invalid taxonomy links or multiple collections/types for one product');

INSERT INTO public.product_category_product (product_id,product_category_id)
SELECT p.target_id,t.target_id FROM market.catalog_links l
JOIN product_map p ON p.tenant=l.tenant AND p.id=l.product_id
JOIN taxonomy_map t ON t.tenant=l.tenant AND t.id=l.taxonomy_id WHERE l.kind='category';

INSERT INTO public.product_tags (product_id,product_tag_id)
SELECT p.target_id,t.target_id FROM market.catalog_links l
JOIN product_map p ON p.tenant=l.tenant AND p.id=l.product_id
JOIN taxonomy_map t ON t.tenant=l.tenant AND t.id=l.taxonomy_id WHERE l.kind='tag';

WITH links AS (
    SELECT p.target_id,
        max(t.target_id) FILTER (WHERE l.kind='collection') AS collection_id,
        max(t.target_id) FILTER (WHERE l.kind='type') AS type_id
    FROM market.catalog_links l
    JOIN product_map p ON p.tenant=l.tenant AND p.id=l.product_id
    JOIN taxonomy_map t ON t.tenant=l.tenant AND t.id=l.taxonomy_id
    GROUP BY p.target_id
)
UPDATE public.product p SET collection_id=l.collection_id,type_id=l.type_id
FROM links l WHERE p.id=l.target_id;

CREATE TEMP TABLE customer_map ON COMMIT DROP AS
SELECT tenant,subject,'mgcus_' || md5(jsonb_build_array(tenant,subject)::text) AS target_id
FROM market.customers;
ALTER TABLE customer_map ADD PRIMARY KEY (tenant,subject), ADD UNIQUE (target_id);

INSERT INTO public.customer (id,email,has_account,company_name,first_name,last_name,phone,metadata,created_at,updated_at)
SELECT m.target_id,s.email,s.has_account,s.company_name,s.first_name,s.last_name,s.phone,
    jsonb_build_object('tenant',s.tenant,'subject',s.subject,'profile',s.metadata),s.created_at,s.updated_at
FROM market.customers s JOIN customer_map m USING (tenant,subject);

INSERT INTO public.customer_address (id,customer_id,address_name,company,metadata,first_name,last_name,
    is_default_billing,is_default_shipping,address_1,address_2,city,province,postal_code,country_code,
    phone,created_at,updated_at)
SELECT shop.pid(a.tenant,a.id),c.target_id,a.address_name,a.company,a.metadata,
    CASE WHEN concat_ws(' ',a.first_name,a.last_name) = a.name THEN a.first_name ELSE a.name END,
    CASE WHEN concat_ws(' ',a.first_name,a.last_name) = a.name THEN a.last_name END,
    a.is_default_billing,a.is_default_shipping,a.line1,a.line2,a.city,a.state,a.postal,a.country,
    a.phone,a.created_at,a.updated_at
FROM market.addresses a JOIN customer_map c USING (tenant,subject);

INSERT INTO public.customer_group (id,name,metadata)
SELECT shop.pid(tenant,id),shop.edits_group_storage_name(tenant,name),
    jsonb_build_object('tenant',tenant,'label',name,'profile',metadata)
FROM market.groups;

INSERT INTO public.customer_group_customer (id,customer_id,customer_group_id)
SELECT 'mggm_' || md5(jsonb_build_array(l.tenant,l.group_id,l.subject)::text),
    c.target_id,shop.pid(l.tenant,l.group_id)
FROM market.group_members l JOIN customer_map c USING (tenant,subject);
