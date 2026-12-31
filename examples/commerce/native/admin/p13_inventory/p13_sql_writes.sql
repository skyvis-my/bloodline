-- Default inventory CSV. Aggregate stock before joining variants so shared
-- inventory has identical quantities on every variant row.
CREATE FUNCTION shop.inventory_sheet(t text, filters jsonb, page_size integer)
RETURNS TABLE(headers text[], records bigint, csv text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
WITH locations AS MATERIALIZED (
    SELECT s.id, s.name FROM public.stock_location s
    WHERE s.deleted_at IS NULL AND (s.metadata->>'tenant' = t OR
        (s.id = 'loc_' || t AND s.metadata->>'tenant' IS NULL))
), items AS MATERIALIZED (
    SELECT owned.external_id, i.id, i.title, coalesce(i.metadata->>'sku',substr(i.sku, length(shop.pid(t, '')) + 1)) AS sku
    FROM shop.catalog_inventory_items(t, filters->>'id') owned
    JOIN public.inventory_item i ON i.id = owned.physical_id
    WHERE (NOT filters ? 'title' OR i.title = filters->>'title')
      AND (NOT filters ? 'location_levels[location_id]' OR EXISTS (
          SELECT FROM public.inventory_level l WHERE l.inventory_item_id = i.id
            AND l.deleted_at IS NULL AND l.location_id =
                shop.catalog_inventory_location(t, filters->>'location_levels[location_id]')))
    ORDER BY owned.external_id COLLATE "C" LIMIT page_size + 1
), levels AS MATERIALIZED (
    SELECT l.inventory_item_id, l.location_id, trim_scale(l.stocked_quantity) AS stocked,
        trim_scale(l.reserved_quantity) AS reserved
    FROM public.inventory_level l JOIN items i ON i.id = l.inventory_item_id
    JOIN locations s ON s.id = l.location_id WHERE l.deleted_at IS NULL
), labels AS (
    SELECT ARRAY['Item Id','Item Sku','Item Title','Item Stocked Quantity','Item Reserved Quantity',
        'Variant Id','Variant Title','Variant Barcode','Variant Ean','Variant Upc'] || ARRAY(
        SELECT 'Location [' || s.name || '] ' || label || ' Quantity'
        FROM locations s CROSS JOIN unnest(ARRAY['Stocked','Reserved','Available'])
            WITH ORDINALITY AS names(label,n) ORDER BY s.id, n) AS names
), listed AS (
    SELECT i.external_id, v.id, ARRAY[i.external_id, i.sku, i.title,
        coalesce(sum(l.stocked),0)::text, coalesce(sum(l.reserved),0)::text,
        coalesce(v.metadata->>'external_id', substr(v.id, length(shop.pid(t, '')) + 1)),
        v.title, v.barcode, v.ean, v.upc] || ARRAY(
            SELECT val FROM locations s LEFT JOIN levels b ON b.inventory_item_id = i.id AND b.location_id = s.id
            CROSS JOIN LATERAL unnest(ARRAY[b.stocked,b.reserved,b.stocked-b.reserved])
                WITH ORDINALITY AS cells(val,n) ORDER BY s.id,n)::text[] AS cells
    FROM items i LEFT JOIN levels l ON l.inventory_item_id = i.id
    LEFT JOIN LATERAL (
        SELECT DISTINCT pv.id, pv.title, pv.metadata, pv.barcode, pv.ean, pv.upc FROM public.product_variant_inventory_item link
        JOIN public.product_variant pv ON pv.id = link.variant_id AND pv.deleted_at IS NULL
        JOIN public.product p ON p.id = pv.product_id AND p.deleted_at IS NULL AND p.metadata->>'tenant' = t
        WHERE link.inventory_item_id = i.id AND link.deleted_at IS NULL
    ) v ON true
    GROUP BY i.id,i.external_id,i.sku,i.title,v.id,v.metadata,v.title,v.barcode,v.ean,v.upc
    ORDER BY i.external_id COLLATE "C",v.id LIMIT page_size + 1
)
SELECT names, (SELECT count(*) FROM listed), shop.catalog_export_csv(names) ||
    coalesce(E'\n' || (SELECT string_agg(shop.catalog_export_csv(cells), E'\n'
        ORDER BY external_id COLLATE "C", id) FROM listed), '')
FROM labels
$$;
