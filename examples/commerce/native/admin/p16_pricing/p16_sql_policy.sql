-- P16 Pricing: Policy helpers for price-list RBAC enforcement.
-- Medusa 2.25.6 separates price_list:* policies from price:* policies.
-- Native uses a single admin flag; these helpers expose the distinction
-- so the Blood layer can enforce granular permissions when available.

-- Check whether a price list creation request includes prices.
-- Returns true when the body contains a non-empty prices array.
CREATE FUNCTION shop.p16_price_list_has_prices(body jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT jsonb_typeof(body->'prices') = 'array' AND jsonb_array_length(body->'prices') > 0;
$$;

-- Validate that a batch price operation requests at least one action.
-- Rejects empty batches before any database work begins.
CREATE FUNCTION shop.p16_price_batch_nonempty(body jsonb) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    creates integer := 0;
    updates integer := 0;
    deletes integer := 0;
BEGIN
    IF jsonb_typeof(body) <> 'object' THEN PERFORM shop.reject(400); END IF;
    IF body ? 'create' AND jsonb_typeof(body->'create') = 'array' THEN
        creates := jsonb_array_length(body->'create');
    END IF;
    IF body ? 'update' AND jsonb_typeof(body->'update') = 'array' THEN
        updates := jsonb_array_length(body->'update');
    END IF;
    IF body ? 'delete' AND jsonb_typeof(body->'delete') = 'array' THEN
        deletes := jsonb_array_length(body->'delete');
    END IF;
    IF creates + updates + deletes = 0 THEN PERFORM shop.reject(400); END IF;
END;
$$;

-- Determine whether a product removal from a price list would delete prices.
-- Returns the count of prices that would be affected for the given products.
-- The tenant parameter ensures isolation; product_ids are external IDs.
CREATE FUNCTION shop.p16_product_removal_affects_prices(t text, list_id text, product_ids jsonb) RETURNS integer
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT count(*) FROM public.price p
    JOIN public.product_variant_price_set link ON link.price_set_id = p.price_set_id
        AND link.deleted_at IS NULL
    JOIN public.product_variant v ON v.id = link.variant_id AND v.deleted_at IS NULL
    WHERE p.price_list_id = shop.pid(t, list_id) AND p.deleted_at IS NULL
      AND v.product_id IN (SELECT shop.pid(t, ext_id #>> '{}')
                           FROM jsonb_array_elements(product_ids) AS ext_id);
$$;

-- Helper to extract distinct variant IDs from a price batch create array.
-- Used by the Blood layer to validate price:create scope against variants.
CREATE FUNCTION shop.p16_batch_create_variant_ids(prices jsonb) RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT COALESCE(array_agg(DISTINCT p->>'variant_id'), ARRAY[]::text[])
    FROM jsonb_array_elements(prices) AS p
    WHERE jsonb_typeof(p->'variant_id') = 'string';
$$;

-- Helper to extract distinct price IDs from a price batch update array.
-- Used by the Blood layer to validate price:update scope against existing prices.
CREATE FUNCTION shop.p16_batch_update_price_ids(prices jsonb) RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT COALESCE(array_agg(DISTINCT p->>'id'), ARRAY[]::text[])
    FROM jsonb_array_elements(prices) AS p
    WHERE jsonb_typeof(p->'id') = 'string';
$$;

-- Helper to extract distinct price IDs from a price batch delete array.
-- Used by the Blood layer to validate price:delete scope.
CREATE FUNCTION shop.p16_batch_delete_price_ids(price_ids jsonb) RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT COALESCE(array_agg(DISTINCT id #>> '{}'), ARRAY[]::text[])
    FROM jsonb_array_elements(price_ids) AS id
    WHERE jsonb_typeof(id) = 'string';
$$;

REVOKE EXECUTE ON FUNCTION shop.p16_price_list_has_prices(jsonb) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION shop.p16_price_batch_nonempty(jsonb) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION shop.p16_product_removal_affects_prices(text, text, jsonb) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION shop.p16_batch_create_variant_ids(jsonb) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION shop.p16_batch_update_price_ids(jsonb) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION shop.p16_batch_delete_price_ids(jsonb) FROM PUBLIC;
