-- P20 Catalog: Request Validation and Error Contracts
-- Implements missing validation parity for catalog taxonomy endpoints.
-- All identifiers prefixed with p20_ to avoid collision with other lanes.

-- ============================================================================
-- Validation Gap 1: Cannot change a global (non-exclusive) product option to exclusive
-- Upstream: product-option.spec.ts L263-278
-- Medusa route handler: packages/modules/product/src/services/product-module-service.ts L1254-1259
-- Error contract: 400 invalid_data "Cannot change product option: <id> from global to exclusive."
-- ============================================================================

CREATE OR REPLACE FUNCTION shop.p20_catalog_option_revise(t text, k text, old_value text, removing boolean, body jsonb)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE oid text;
DECLARE vid text;
DECLARE next_value text;
DECLARE current_exclusive boolean;
BEGIN
    IF k COLLATE "C" !~ '^[A-Za-z0-9_-]{1,64}$'
        OR (old_value <> '' AND NOT shop.catalog_option_choice(old_value))
        OR (NOT removing AND (jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb
            OR jsonb_typeof(body->'metadata') NOT IN ('object', 'null')
            OR octet_length((body->'metadata')::text) > 1024)) THEN PERFORM shop.reject(400); END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('catalog-options:' || t, 0));
    SELECT o.id, o.is_exclusive INTO oid, current_exclusive FROM public.product_option o
    WHERE o.deleted_at IS NULL AND o.metadata->>'tenant' = t AND o.metadata->>'external_id' = k
    FOR NO KEY UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF old_value = '' THEN
        IF removing THEN
            IF EXISTS (SELECT FROM public.product_product_option l WHERE l.product_option_id = oid
                AND l.deleted_at IS NULL) OR EXISTS (
                SELECT FROM public.product p JOIN public.product_variant v ON v.product_id = p.id
                WHERE p.metadata->>'tenant' = t AND p.deleted_at IS NULL AND v.deleted_at IS NULL
                  AND v.metadata->'options' ? k
            ) OR EXISTS (
                SELECT FROM public.product_option_value v JOIN public.product_variant_option l ON l.option_value_id = v.id
                JOIN public.product_variant variant ON variant.id = l.variant_id
                WHERE v.option_id = oid AND v.deleted_at IS NULL AND variant.deleted_at IS NULL
            ) THEN PERFORM shop.reject(409); END IF;
            UPDATE public.product_option SET deleted_at = now(), updated_at = now() WHERE id = oid;
            UPDATE public.product_option_value SET deleted_at = now(), updated_at = now()
            WHERE option_id = oid AND deleted_at IS NULL;
        ELSE
            IF body - ARRAY['is_exclusive','metadata','ranks'] <> '{}'::jsonb
                OR jsonb_typeof(body->'is_exclusive') <> 'boolean' THEN PERFORM shop.reject(400); END IF;
            -- VALIDATION FIX: Cannot change a global (non-exclusive) option to exclusive
            IF (body->>'is_exclusive')::boolean = true AND current_exclusive = false THEN
                PERFORM shop.api_error(400, 'invalid_data', format(
                    'Cannot change product option: %s from global to exclusive.', oid));
            END IF;
            PERFORM shop.catalog_option_validate_ranks(body->'ranks', (SELECT jsonb_agg(v.value)
                FROM public.product_option_value v WHERE v.option_id = oid AND v.deleted_at IS NULL));
            UPDATE public.product_option o SET is_exclusive = coalesce((body->>'is_exclusive')::boolean, o.is_exclusive),
                metadata = CASE WHEN body ? 'metadata' THEN o.metadata || jsonb_build_object('properties',
                    coalesce(nullif(body->'metadata', 'null'::jsonb), '{}'::jsonb)) ELSE o.metadata END,
                updated_at = now() WHERE o.id = oid;
            IF body ? 'ranks' THEN
                UPDATE public.product_option_value v SET rank = (body->'ranks'->>v.value)::integer,
                    updated_at = now() WHERE v.option_id = oid AND v.deleted_at IS NULL;
            END IF;
        END IF;
    ELSE
        SELECT v.id INTO vid FROM public.product_option_value v
        WHERE v.option_id = oid AND v.value = old_value AND v.deleted_at IS NULL FOR NO KEY UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        next_value := coalesce(body->>'value', old_value);
        IF NOT removing AND (body - ARRAY['value','metadata'] <> '{}'::jsonb
            OR jsonb_typeof(body->'value') <> 'string' OR NOT shop.catalog_option_choice(next_value)) THEN
            PERFORM shop.reject(400);
        END IF;
        IF (removing OR next_value <> old_value) AND (
            EXISTS (SELECT FROM public.product p JOIN public.product_variant v ON v.product_id = p.id
                WHERE p.metadata->>'tenant' = t AND p.deleted_at IS NULL AND v.deleted_at IS NULL
                    AND v.metadata->'options'->>k = old_value)
            OR EXISTS (SELECT FROM public.product_variant_option l JOIN public.product_variant v ON v.id = l.variant_id
                WHERE l.option_value_id = vid AND v.deleted_at IS NULL)
        ) THEN PERFORM shop.reject(409); END IF;
        IF removing THEN
            UPDATE public.product_product_option_value SET deleted_at = now(), updated_at = now()
            WHERE product_option_value_id = vid AND deleted_at IS NULL;
            UPDATE public.product_option_value SET deleted_at = now(), updated_at = now() WHERE id = vid;
        ELSE
            UPDATE public.product_option_value v SET value = next_value,
                metadata = CASE WHEN body ? 'metadata' THEN coalesce(nullif(body->'metadata', 'null'::jsonb),
                    '{}'::jsonb) ELSE v.metadata END, updated_at = now() WHERE v.id = vid;
        END IF;
    END IF;
    IF removing THEN
        RETURN jsonb_build_object('deleted', true, 'id', coalesce(nullif(old_value, ''), k));
    END IF;
    RETURN jsonb_build_object('product_option', shop.catalog_option_read(t, k, true));
EXCEPTION WHEN unique_violation THEN PERFORM shop.reject(409); RETURN NULL;
END;
$$;

-- ============================================================================
-- Wire the validated function into the API entry point
-- Replaces shop.api_option_change to use p20_catalog_option_revise
-- ============================================================================

CREATE OR REPLACE FUNCTION shop.api_option_change(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.p20_catalog_option_revise(t, rid, '', false, body);
END;
$$;
