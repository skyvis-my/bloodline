-- p03: Extended field selection helpers for cart responses.
-- These functions support arbitrary ?fields= expansion beyond the current
-- +region.created_at limitation in shop.cart_get. They are designed to be
-- called from within shop.cart_get or a replacement projection function.
-- Integrator note: wire p03_cart_field_mask into shop.cart_get's field parsing.

-- Parse a comma-separated fields parameter into a set of allowed expansions.
-- Returns a jsonb object with keys representing field paths that should be included.
-- Example input: '+items.*,+items.adjustments,+region.*'
CREATE FUNCTION shop.p03_cart_field_mask(fields_param text) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
DECLARE
    result jsonb := '{}'::jsonb;
    part text;
BEGIN
    IF fields_param IS NULL OR fields_param = '' THEN
        RETURN result;
    END IF;
    FOR part IN SELECT unnest(string_to_array(fields_param, ',')) LOOP
        -- Strip leading + if present
        part := ltrim(part, '+');
        -- Normalize whitespace
        part := trim(part);
        IF part <> '' THEN
            result := result || jsonb_build_object(part, true);
        END IF;
    END LOOP;
    RETURN result;
END;
$$;

-- Check if a specific field path should be included based on the mask.
-- Supports wildcard patterns: 'items.*' matches any 'items.' prefix.
CREATE FUNCTION shop.p03_field_included(mask jsonb, field_path text) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT COALESCE(
        mask ? field_path,
        EXISTS (
            SELECT FROM jsonb_each_text(mask)
            WHERE key LIKE field_path || '.%' OR key = replace(field_path, '.' || split_part(field_path, '.', -1), '.*')
        ),
        false
    );
$$;

-- Project item-level fields based on the field mask.
-- Returns a jsonb object containing only the requested item sub-fields.
CREATE FUNCTION shop.p03_project_item_fields(
    base_item jsonb,
    mask jsonb,
    held_locale text
) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb := '{}'::jsonb;
    t text;
BEGIN
    -- Always include base scalar fields
    result := jsonb_build_object(
        'id', base_item->'id',
        'quantity', base_item->'quantity',
        'unit_price', base_item->'unit_price',
        'compare_at_unit_price', base_item->'compare_at_unit_price',
        'is_tax_inclusive', base_item->'is_tax_inclusive',
        'is_discountable', base_item->'is_discountable',
        'subtotal', base_item->'subtotal',
        'discount_total', base_item->'discount_total',
        'tax_total', base_item->'tax_total',
        'total', base_item->'total'
    );

    -- Conditionally include expanded fields
    IF shop.p03_field_included(mask, 'metadata') OR shop.p03_field_included(mask, 'items.metadata') THEN
        result := result || jsonb_build_object('metadata', base_item->'metadata');
    END IF;

    IF shop.p03_field_included(mask, 'adjustments') OR shop.p03_field_included(mask, 'items.adjustments') THEN
        result := result || jsonb_build_object('adjustments', base_item->'adjustments');
    END IF;

    IF shop.p03_field_included(mask, 'tax_lines') OR shop.p03_field_included(mask, 'items.tax_lines') THEN
        result := result || jsonb_build_object('tax_lines', base_item->'tax_lines');
    END IF;

    IF shop.p03_field_included(mask, 'product') OR shop.p03_field_included(mask, 'items.product') THEN
        result := result || jsonb_build_object('product', base_item->'product');
    END IF;

    IF shop.p03_field_included(mask, 'variant_title') OR shop.p03_field_included(mask, 'items.variant_title') THEN
        result := result || jsonb_build_object('variant_title', base_item->'variant_title');
    END IF;

    IF shop.p03_field_included(mask, 'product_title') OR shop.p03_field_included(mask, 'items.product_title') THEN
        result := result || jsonb_build_object('product_title', base_item->'product_title');
    END IF;

    IF shop.p03_field_included(mask, 'product_description') OR shop.p03_field_included(mask, 'items.product_description') THEN
        result := result || jsonb_build_object('product_description', base_item->'product_description');
    END IF;

    RETURN result;
END;
$$;

-- Project region-level fields based on the field mask.
-- Extends beyond the current +region.created_at limitation.
CREATE FUNCTION shop.p03_project_region_fields(
    base_region jsonb,
    mask jsonb
) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb := base_region;
BEGIN
    -- If no specific region fields requested beyond defaults, return as-is
    IF NOT (shop.p03_field_included(mask, 'region.metadata') OR
            shop.p03_field_included(mask, 'region.countries') OR
            shop.p03_field_included(mask, 'region.payment_providers') OR
            shop.p03_field_included(mask, 'region.*')) THEN
        RETURN result;
    END IF;

    -- Currently region.metadata is excluded by design in shop.cart_get.
    -- This function provides the hook for future expansion.
    -- Integrator: join public.region and include metadata when mask allows.

    RETURN result;
END;
$$;

-- Compute cart totals matching Medusa's formula:
-- total = subtotal + shipping_total + tax_total - discount_total
-- This mirrors shop.checkout_totals but exposes the computation for
-- query.graph-style projections.
CREATE FUNCTION shop.p03_cart_totals(
    item_subtotal bigint,
    shipping_subtotal bigint,
    discount_total bigint,
    tax_total bigint
) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'subtotal', item_subtotal + shipping_subtotal,
        'item_subtotal', item_subtotal,
        'shipping_subtotal', shipping_subtotal,
        'discount_total', discount_total,
        'tax_total', tax_total,
        'total', item_subtotal + shipping_subtotal + tax_total - discount_total
    );
$$;

-- Count completed carts for a tenant (for admin reporting, not exposed in Store API).
-- This supports the "completed carts" gap identified in the audit.
CREATE FUNCTION shop.p03_completed_cart_count(t text, who text) RETURNS bigint
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT count(*)
    FROM public.cart c
    WHERE c.metadata->>'tenant' = t
      AND c.metadata->>'subject' = who
      AND c.completed_at IS NOT NULL
      AND c.deleted_at IS NULL;
$$;

-- Retrieve a completed cart by ID with full details.
-- Mirrors shop.cart_get but explicitly allows completed carts.
CREATE FUNCTION shop.p03_completed_cart_get(t text, who text, rid text) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_build_object('cart', jsonb_build_object(
        'id', c.id,
        'email', c.email,
        'customer_id', c.customer_id,
        'metadata', c.metadata->'store_metadata',
        'locale', c.locale,
        'sales_channel_id', (SELECT coalesce(ch.metadata->>'external_id', ch.id)
            FROM public.sales_channel ch WHERE ch.id = c.sales_channel_id AND ch.metadata->>'tenant' = t),
        'region_id', (SELECT coalesce(r.metadata->>'external_id', r.id)
            FROM shop.store_regions(t) r WHERE r.id = c.region_id),
        'currency_code', c.currency_code,
        'version', c.metadata->'version',
        'completed', c.completed_at IS NOT NULL,
        'completed_at', c.completed_at,
        'created_at', c.created_at,
        'updated_at', c.updated_at
    )) INTO result
    FROM public.cart c
    WHERE c.id = rid
      AND c.metadata->>'tenant' = t
      AND c.metadata->>'subject' = who
      AND c.completed_at IS NOT NULL
      AND c.deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN result;
END;
$$;

REVOKE EXECUTE ON FUNCTION
    shop.p03_cart_field_mask(text),
    shop.p03_field_included(jsonb, text),
    shop.p03_project_item_fields(jsonb, jsonb, text),
    shop.p03_project_region_fields(jsonb, jsonb),
    shop.p03_cart_totals(bigint, bigint, bigint, bigint),
    shop.p03_completed_cart_count(text, text),
    shop.p03_completed_cart_get(text, text, text)
FROM PUBLIC;
