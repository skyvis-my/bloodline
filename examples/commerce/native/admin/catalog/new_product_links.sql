-- Create-time category and shipping-profile links for the compact product
-- create path. Both callers pass the internal product id, so tenant ownership
-- is re-proven here before any link row is written.
CREATE FUNCTION shop.catalog_product_create_links(t text, product_id text, body jsonb)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    category_ids text[];
    locked_categories text[];
    profile_id text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF NOT body ?| ARRAY['categories','shipping_profile_id'] THEN RETURN; END IF;

    IF body ? 'categories' THEN
        IF jsonb_typeof(body->'categories') <> 'array' OR EXISTS (
            SELECT FROM jsonb_array_elements(body->'categories') AS selected(category)
            WHERE jsonb_typeof(category) <> 'object' OR category - 'id' <> '{}'::jsonb
                OR jsonb_typeof(category->'id') IS DISTINCT FROM 'string'
        ) THEN PERFORM shop.reject(400); END IF;
        category_ids := shop.catalog_groups_ids(coalesce((
            SELECT jsonb_agg(category->'id')
            FROM jsonb_array_elements(body->'categories') AS selected(category)
        ), '[]'::jsonb), 128, true);
    END IF;
    IF body ? 'shipping_profile_id' THEN
        IF jsonb_typeof(body->'shipping_profile_id') IS DISTINCT FROM 'string'
           OR NOT shop.catalog_link_handle(body->>'shipping_profile_id') THEN
            PERFORM shop.reject(400);
        END IF;
        profile_id := shop.pid(t, body->>'shipping_profile_id');
    END IF;

    -- Group rows are locked ahead of the product re-check, in id order, matching
    -- the ordering used by catalog_groups_change and the taxonomy route. Both
    -- callers already hold the product lock, so its FOR UPDATE is a no-op there.
    IF category_ids IS NOT NULL THEN
        SELECT ARRAY(
            SELECT c.id FROM public.product_category c
            WHERE c.id = ANY(category_ids) AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
            ORDER BY c.id FOR NO KEY UPDATE
        ) INTO locked_categories;
        IF cardinality(locked_categories) <> cardinality(category_ids) THEN PERFORM shop.reject(404); END IF;
    END IF;
    IF profile_id IS NOT NULL THEN
        PERFORM FROM public.shipping_profile sp
        WHERE sp.id = profile_id AND sp.deleted_at IS NULL
            AND shop.shipping_registry_tenant(sp.id) = t FOR NO KEY UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    END IF;

    PERFORM FROM public.product p
    WHERE p.id = product_id AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF locked_categories IS NOT NULL THEN
        INSERT INTO public.product_category_product (product_id, product_category_id)
        SELECT product_id, category FROM unnest(locked_categories) AS entries(category)
        ON CONFLICT DO NOTHING;
    END IF;
    -- Medusa keeps one live profile per product, so replacing an existing link is
    -- the caller's job. The primary key is the pair and has no soft-delete rescue.
    IF profile_id IS NOT NULL THEN
        INSERT INTO public.product_shipping_profile (id, product_id, shipping_profile_id)
        VALUES (shop.uid('psp_'), product_id, profile_id);
    END IF;
END;
$$;

GRANT INSERT (id, product_id, shipping_profile_id) ON public.product_shipping_profile TO shop;
