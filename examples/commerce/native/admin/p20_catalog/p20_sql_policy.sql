-- P20 Catalog: Authorization and Policy SQL
-- Implements role/permission checks, publishable-key sales-channel scoping,
-- and locale-aware option resolution for collections, categories, tags, types,
-- variants, options and option translations.
--
-- This file complements p20_sql_reads.sql which covers gaps 1-3 and 5
-- (title/is_exclusive fields and q/is_exclusive filtering).
-- This file focuses on:
--   - Gap 4: Locale-aware option translation resolution
--   - Collection/category product membership authorization
--   - Sales-channel scoping policy helpers

-- ============================================================================
-- Product Option Translations: Locale-aware resolution (Gap 4)
-- ============================================================================
-- The upstream spec product-option-translation.spec.ts tests:
--   GET /store/product-options?locale=de-DE
--   GET /store/product-options/:id with x-medusa-locale: de-DE header
-- expecting translated titles and values from the translation module.

CREATE FUNCTION shop.p20_option_translation(t text, reference_type text, reference_id text, locale_code text, field_name text)
RETURNS text
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT tr.value
    FROM public.translation tr
    JOIN public.locale loc ON loc.code = tr.locale_code AND loc.deleted_at IS NULL
    WHERE tr.resource_type = reference_type
      AND tr.resource_id = reference_id
      AND tr.field_name = field_name
      AND tr.locale_code = locale_code
      AND tr.deleted_at IS NULL
    LIMIT 1;
$$;

-- Resolves a single option's document with locale-aware title and value translations.
-- Falls back to original values when no translation exists for the given locale.
CREATE FUNCTION shop.p20_store_option_with_locale(t text, option_key text, locale_code text)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    base_doc jsonb;
    translated_title text;
    result jsonb;
BEGIN
    -- Get the base option document from the store-scoped rows (published products only)
    SELECT jsonb_build_object(
        'id', o.id,
        'title', o.title,
        'is_exclusive', o.is_exclusive,
        'values', coalesce(jsonb_agg(DISTINCT v.value ORDER BY v.value)
            FILTER (WHERE v.value IS NOT NULL), '[]'::jsonb)
    ) INTO base_doc
    FROM public.product p
    JOIN public.product_product_option link ON link.product_id = p.id AND link.deleted_at IS NULL
    JOIN public.product_option o ON o.id = link.product_option_id AND o.deleted_at IS NULL
    LEFT JOIN public.product_product_option_value choice
      ON choice.product_product_option_id = link.id AND choice.deleted_at IS NULL
    LEFT JOIN public.product_option_value v
      ON v.id = choice.product_option_value_id AND v.option_id = o.id AND v.deleted_at IS NULL
    WHERE p.metadata->>'tenant' = t AND p.status = 'published' AND p.deleted_at IS NULL
      AND shop.channel_allows(p.id)
      AND o.id = option_key
    GROUP BY o.id, o.title, o.is_exclusive;

    IF base_doc IS NULL THEN PERFORM shop.reject(404); END IF;

    -- Resolve translated title if available
    translated_title := shop.p20_option_translation(t, 'product_option', option_key, locale_code, 'title');

    -- Build result with translated title if found
    result := base_doc;
    IF translated_title IS NOT NULL THEN
        result := result || jsonb_build_object('title', translated_title);
    END IF;

    -- Resolve translated values if available
    result := result || jsonb_build_object('values', (
        SELECT coalesce(jsonb_agg(
            CASE
                WHEN tv.translated_value IS NOT NULL THEN tv.translated_value
                ELSE tv.original_value
            END ORDER BY tv.original_value
        ), '[]'::jsonb)
        FROM (
            SELECT v.value AS original_value,
                   shop.p20_option_translation(t, 'product_option_value', v.id, locale_code, 'value') AS translated_value
            FROM public.product_option_value v
            WHERE v.option_id = option_key AND v.deleted_at IS NULL
        ) tv
    ));

    RETURN result;
END;
$$;

-- Store option list with optional locale parameter for translation resolution.
-- Supports q, is_exclusive, and locale query parameters.
CREATE FUNCTION shop.p20_api_store_option_list_locale(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    locale_code text := body->>'locale';
    term text := body->>'q';
    exclusive_filter boolean;
    has_exclusive boolean := body ? 'is_exclusive';
    result jsonb;
BEGIN
    -- Validate query parameters
    IF body - ARRAY['q','is_exclusive','locale'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF locale_code IS NOT NULL AND (octet_length(locale_code) > 20 OR locale_code !~ '^[a-z]{2}(-[A-Z]{2})?$') THEN
        PERFORM shop.reject(400);
    END IF;
    IF term IS NOT NULL AND (octet_length(term) > 128 OR term = '') THEN
        PERFORM shop.reject(400);
    END IF;
    IF has_exclusive AND jsonb_typeof(body->'is_exclusive') <> 'boolean' THEN
        PERFORM shop.reject(400);
    END IF;
    IF has_exclusive THEN
        exclusive_filter := (body->>'is_exclusive')::boolean;
    END IF;

    -- Query base options with filtering
    WITH base_options AS (
        SELECT o.id, o.title, o.is_exclusive,
               coalesce(jsonb_agg(DISTINCT v.value ORDER BY v.value)
                   FILTER (WHERE v.value IS NOT NULL), '[]'::jsonb) AS values
        FROM public.product p
        JOIN public.product_product_option link ON link.product_id = p.id AND link.deleted_at IS NULL
        JOIN public.product_option o ON o.id = link.product_option_id AND o.deleted_at IS NULL
        LEFT JOIN public.product_product_option_value choice
          ON choice.product_product_option_id = link.id AND choice.deleted_at IS NULL
        LEFT JOIN public.product_option_value v
          ON v.id = choice.product_option_value_id AND v.option_id = o.id AND v.deleted_at IS NULL
        WHERE p.metadata->>'tenant' = t AND p.status = 'published' AND p.deleted_at IS NULL
          AND shop.channel_allows(p.id)
          AND (term IS NULL OR term = '' OR o.title ILIKE '%' || term || '%')
          AND (NOT has_exclusive OR o.is_exclusive = exclusive_filter)
        GROUP BY o.id, o.title, o.is_exclusive
    )
    SELECT CASE
        WHEN locale_code IS NULL THEN
            jsonb_build_object('product_options',
                coalesce(jsonb_agg(jsonb_build_object('id', bo.id, 'title', bo.title,
                    'is_exclusive', bo.is_exclusive, 'values', bo.values) ORDER BY bo.id), '[]'::jsonb),
                'count', count(*))
        ELSE
            jsonb_build_object('product_options',
                coalesce(jsonb_agg(shop.p20_store_option_with_locale(t, bo.id, locale_code) ORDER BY bo.id), '[]'::jsonb),
                'count', count(*))
    END INTO result
    FROM base_options bo;

    RETURN coalesce(result, jsonb_build_object('product_options', '[]'::jsonb, 'count', 0));
END;
$$;

-- Store option detail with optional locale parameter for translation resolution.
CREATE FUNCTION shop.p20_api_store_option_detail_locale(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    locale_code text := body->>'locale';
    result jsonb;
BEGIN
    IF rid IS NULL OR rid = '' THEN PERFORM shop.reject(404); END IF;

    IF locale_code IS NOT NULL AND (octet_length(locale_code) > 20 OR locale_code !~ '^[a-z]{2}(-[A-Z]{2})?$') THEN
        PERFORM shop.reject(400);
    END IF;

    IF locale_code IS NULL THEN
        -- No locale: return base document
        SELECT jsonb_build_object('product_option',
            jsonb_build_object('id', o.id, 'title', o.title, 'is_exclusive', o.is_exclusive,
                'values', coalesce(jsonb_agg(DISTINCT v.value ORDER BY v.value)
                    FILTER (WHERE v.value IS NOT NULL), '[]'::jsonb)))
        INTO result
        FROM public.product p
        JOIN public.product_product_option link ON link.product_id = p.id AND link.deleted_at IS NULL
        JOIN public.product_option o ON o.id = link.product_option_id AND o.deleted_at IS NULL
        LEFT JOIN public.product_product_option_value choice
          ON choice.product_product_option_id = link.id AND choice.deleted_at IS NULL
        LEFT JOIN public.product_option_value v
          ON v.id = choice.product_option_value_id AND v.option_id = o.id AND v.deleted_at IS NULL
        WHERE p.metadata->>'tenant' = t AND p.status = 'published' AND p.deleted_at IS NULL
          AND shop.channel_allows(p.id)
          AND o.id = rid
        GROUP BY o.id, o.title, o.is_exclusive;
    ELSE
        -- With locale: resolve translations
        SELECT jsonb_build_object('product_option',
            shop.p20_store_option_with_locale(t, rid, locale_code)
        ) INTO result;
    END IF;

    IF NOT FOUND OR result->'product_option' = 'null'::jsonb THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

-- ============================================================================
-- Collection product membership: Authorization for batch link operations
-- ============================================================================
-- Validates that products being added/removed from a collection belong to the
-- same tenant. This is called before the actual link mutation to enforce
-- tenant isolation at the policy level.

CREATE FUNCTION shop.p20_collection_validate_products(t text, collection_id text, product_ids jsonb)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    pid text;
BEGIN
    -- Verify collection exists and belongs to tenant
    IF NOT EXISTS (
        SELECT FROM public.product_collection c
        WHERE c.id = collection_id AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    ) THEN
        PERFORM shop.reject(404);
    END IF;

    -- Validate each product ID format and existence
    FOR pid IN SELECT value FROM jsonb_array_elements_text(product_ids) LOOP
        IF NOT EXISTS (
            SELECT FROM public.product p
            WHERE p.id = shop.pid(t, pid) AND p.metadata->>'external_id' = pid
              AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
        ) THEN
            PERFORM shop.reject(404);
        END IF;
    END LOOP;
END;
$$;

-- ============================================================================
-- Category product membership: Authorization for batch link operations
-- ============================================================================
-- Validates that products being added/removed from a category belong to the
-- same tenant. Prevents cross-tenant product linking.

CREATE FUNCTION shop.p20_category_validate_products(t text, category_id text, product_ids jsonb)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    pid text;
BEGIN
    -- Verify category exists and belongs to tenant
    IF NOT EXISTS (
        SELECT FROM public.product_category c
        WHERE c.id = category_id AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    ) THEN
        PERFORM shop.reject(404);
    END IF;

    -- Validate each product ID format and existence
    FOR pid IN SELECT value FROM jsonb_array_elements_text(product_ids) LOOP
        IF NOT EXISTS (
            SELECT FROM public.product p
            WHERE p.id = shop.pid(t, pid) AND p.metadata->>'external_id' = pid
              AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
        ) THEN
            PERFORM shop.reject(404);
        END IF;
    END LOOP;
END;
$$;

-- Grant execute permissions to shop role for the new policy functions
REVOKE EXECUTE ON FUNCTION
    shop.p20_option_translation(text,text,text,text,text),
    shop.p20_store_option_with_locale(text,text,text),
    shop.p20_api_store_option_list_locale(text,text,text,text,text,jsonb),
    shop.p20_api_store_option_detail_locale(text,text,text,text,text,jsonb),
    shop.p20_collection_validate_products(text,text,jsonb),
    shop.p20_category_validate_products(text,text,jsonb)
FROM PUBLIC;
