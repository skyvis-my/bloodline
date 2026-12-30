-- P05 Product SQL policy: authorization and policy verification helpers for
-- product CRUD, variants, import/export, SKU search, and publishable-key
-- scoping. All names prefixed with p05_ to avoid collisions.
--
-- This lane covers:
--   - Admin product CRUD (create, read, update, delete, batch)
--   - Variant management (create, update, delete, batch, inventory links)
--   - Option management (batch add/remove/reorder)
--   - Image-variant link batching
--   - Import (legacy CSV and modern JSON file_key)
--   - Export (CSV/JSON artifact generation)
--   - SKU search (q parameter matching variant SKU/title)
--   - Store product listing with publishable key + sales channel scoping
--
-- Authorization model:
--   - Admin routes: enforced by admin_bridge.blood actor.admin check
--   - Store routes: enforced by publishable key validation + sales channel scoping
--   - Import/export: require product_variant:create/update/delete + sales_channel:update
--     (Medusa RBAC), simplified to admin flag in native implementation

-- ============================================================================
-- Publishable key validation for store product routes
-- ============================================================================

-- Validate that a publishable key exists, is not revoked, and belongs to the
-- tenant. Returns the key record. Used by store product list/get to scope
-- access to specific sales channels.
--
-- Medusa behavior (store/product.spec.ts declarations 132-138, 172-176):
--   - Invalid PK → 400 "A valid publishable key is required..."
--   - SC not in PK scope → 400 "Requested sales channel is not part of the publishable key"
--   - PK with no channel restrictions → all tenant channels accessible
CREATE FUNCTION shop.p05_validate_store_publishable_key(
    t text,
    key_id text
) RETURNS public.api_key
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    k public.api_key;
BEGIN
    IF key_id IS NULL OR length(key_id) < 37 THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT * INTO k FROM public.api_key
    WHERE id = key_id
      AND type = 'publishable'
      AND deleted_at IS NULL
      AND (revoked_at IS NULL OR revoked_at > CURRENT_TIMESTAMP);

    IF NOT FOUND THEN
        PERFORM shop.reject(400);
    END IF;

    -- Verify tenant ownership via the key ID prefix pattern
    IF NOT starts_with(k.id, shop.keyadmin_prefix(t)) THEN
        PERFORM shop.reject(400);
    END IF;

    RETURN k;
END $$;

-- Get the sales channel external IDs associated with a publishable key for the
-- given tenant. Returns an array of channel external IDs. Empty array means
-- the key has no channel restrictions (can access all tenant channels).
--
-- Medusa behavior: PK with no linked channels allows access to all channels.
CREATE FUNCTION shop.p05_key_sales_channels(
    t text,
    key_id text
) RETURNS text[]
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT COALESCE(
        ARRAY_AGG(c.metadata->>'external_id' ORDER BY c.metadata->>'external_id'),
        ARRAY[]::text[]
    )
    FROM public.publishable_api_key_sales_channel binding
    JOIN public.sales_channel c ON c.id = binding.sales_channel_id
    WHERE binding.publishable_key_id = key_id
      AND binding.deleted_at IS NULL
      AND c.deleted_at IS NULL
      AND c.metadata->>'tenant' = t
$$;

-- Check if a sales channel (by external_id) is accessible through the given
-- publishable key. Returns true if the key has no channel restrictions or if
-- the channel is explicitly linked to the key.
--
-- Medusa behavior (store/product.spec.ts declarations 133-135, 174-176):
--   - SC param overrides PK channels but must be in PK scope
--   - If SC not in PK → 400 "Requested sales channel is not part of the publishable key"
CREATE FUNCTION shop.p05_key_allows_channel(
    t text,
    key_id text,
    channel_external_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    channels text[];
BEGIN
    channels := shop.p05_key_sales_channels(t, key_id);

    -- No channel restrictions means all channels are accessible
    IF cardinality(channels) = 0 THEN
        RETURN true;
    END IF;

    RETURN channel_external_id = ANY(channels);
END $$;

-- Validate that requested sales channels are within the publishable key's
-- scope. Raises 400 if any requested channel is not linked to the key.
--
-- This implements Medusa's filterByValidSalesChannels middleware behavior.
CREATE FUNCTION shop.p05_validate_sales_channels_in_key_scope(
    t text,
    key_id text,
    requested_channels text[]
) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    allowed_channels text[];
    invalid_channel text;
BEGIN
    IF cardinality(requested_channels) = 0 THEN
        RETURN;
    END IF;

    allowed_channels := shop.p05_key_sales_channels(t, key_id);

    -- No restrictions means all channels allowed
    IF cardinality(allowed_channels) = 0 THEN
        RETURN;
    END IF;

    -- Check each requested channel is in the allowed set
    FOR invalid_channel IN SELECT unnest(requested_channels) EXCEPT SELECT unnest(allowed_channels) LOOP
        PERFORM shop.reject(400);
    END LOOP;
END $$;

-- ============================================================================
-- Sales channel scoping for product queries
-- ============================================================================

-- Check if a product is accessible through the given sales channels.
-- Returns true if the product is linked to at least one of the provided
-- channel external IDs, or if no channels are specified (public access).
--
-- Medusa behavior: products must be linked to a sales channel to be visible
-- in store listings. Admin can see all products regardless of channel.
CREATE FUNCTION shop.p05_product_accessible_via_channels(
    t text,
    product_id text,
    channel_external_ids text[]
) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.product_sales_channel link
        JOIN public.sales_channel c ON c.id = link.sales_channel_id
            AND c.deleted_at IS NULL
            AND c.metadata->>'tenant' = t
        WHERE link.product_id = shop.pid(t, product_id)
          AND link.deleted_at IS NULL
          AND (cardinality(channel_external_ids) = 0
               OR c.metadata->>'external_id' = ANY(channel_external_ids))
    )
$$;

-- Get the sales channel external IDs that a product is linked to.
-- Returns an empty array if the product has no channel links.
CREATE FUNCTION shop.p05_product_sales_channels(
    t text,
    product_id text
) RETURNS text[]
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT COALESCE(
        ARRAY_AGG(c.metadata->>'external_id' ORDER BY c.metadata->>'external_id'),
        ARRAY[]::text[]
    )
    FROM public.product_sales_channel link
    JOIN public.sales_channel c ON c.id = link.sales_channel_id
        AND c.deleted_at IS NULL
        AND c.metadata->>'tenant' = t
    WHERE link.product_id = shop.pid(t, product_id)
      AND link.deleted_at IS NULL
$$;

-- ============================================================================
-- Import/export authorization helpers
-- ============================================================================

-- Validate import permissions. In Medusa, this requires:
--   - product:create, product:update
--   - product_variant:create, product_variant:update, product_variant:delete
--   - sales_channel:update
--
-- In the native implementation, this is simplified to the admin flag check
-- in admin_bridge.blood. This function provides an audit hook for future
-- fine-grained RBAC support.
--
-- Returns true if the actor has permission to import products.
CREATE FUNCTION shop.p05_can_import_products(
    t text,
    actor_subject text,
    is_admin boolean
) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    -- Native implementation: only admin users can import
    SELECT is_admin;
$$;

-- Validate export permissions. Similar to import, but read-only.
-- In Medusa, this requires product:read permission.
--
-- Returns true if the actor has permission to export products.
CREATE FUNCTION shop.p05_can_export_products(
    t text,
    actor_subject text,
    is_admin boolean
) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    -- Native implementation: only admin users can export
    SELECT is_admin;
$$;

-- Record an import transaction start for audit purposes.
-- Returns the transaction ID for the import session.
CREATE FUNCTION shop.p05_record_import_start(
    t text,
    actor_subject text,
    file_name text,
    file_size bigint,
    mime_type text
) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    txn_id text;
BEGIN
    txn_id := shop.uid('imp_');

    INSERT INTO public.import_transaction
        (id, metadata, created_at)
    VALUES (
        shop.pid(t, txn_id),
        jsonb_build_object(
            'tenant', t,
            'actor', actor_subject,
            'file_name', file_name,
            'file_size', file_size,
            'mime_type', mime_type,
            'status', 'staged'
        ),
        CURRENT_TIMESTAMP
    );

    RETURN txn_id;
END $$;

-- Update import transaction status to confirmed.
CREATE FUNCTION shop.p05_record_import_confirm(
    t text,
    txn_id text,
    created_count integer,
    updated_count integer
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    UPDATE public.import_transaction
    SET metadata = jsonb_set(
            metadata,
            '{status}',
            '"confirmed"'
        ) || jsonb_build_object(
            'created_count', created_count,
            'updated_count', updated_count,
            'confirmed_at', CURRENT_TIMESTAMP
        ),
        updated_at = CURRENT_TIMESTAMP
    WHERE id = shop.pid(t, txn_id)
      AND metadata->>'tenant' = t;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;
END $$;

-- Record an export transaction start for audit purposes.
-- Returns the transaction ID for the export session.
CREATE FUNCTION shop.p05_record_export_start(
    t text,
    actor_subject text,
    filter_spec jsonb
) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    txn_id text;
BEGIN
    txn_id := shop.uid('exp_');

    INSERT INTO public.export_transaction
        (id, metadata, created_at)
    VALUES (
        shop.pid(t, txn_id),
        jsonb_build_object(
            'tenant', t,
            'actor', actor_subject,
            'filter_spec', filter_spec,
            'status', 'processing'
        ),
        CURRENT_TIMESTAMP
    );

    RETURN txn_id;
END $$;

-- Update export transaction status to completed with artifact reference.
CREATE FUNCTION shop.p05_record_export_complete(
    t text,
    txn_id text,
    artifact_id text,
    row_count integer
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    UPDATE public.export_transaction
    SET metadata = jsonb_set(
            metadata,
            '{status}',
            '"completed"'
        ) || jsonb_build_object(
            'artifact_id', artifact_id,
            'row_count', row_count,
            'completed_at', CURRENT_TIMESTAMP
        ),
        updated_at = CURRENT_TIMESTAMP
    WHERE id = shop.pid(t, txn_id)
      AND metadata->>'tenant' = t;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;
END $$;

-- ============================================================================
-- SKU search authorization
-- ============================================================================

-- Validate SKU search parameters. Ensures the search term is within bounds
-- and does not contain control characters.
--
-- Medusa behavior (product-sku-search.spec.ts):
--   - Exact SKU match returns 1 product
--   - Partial SKU match returns matching products
--   - Case-insensitive matching
--   - Nonexistent SKU returns empty array
CREATE FUNCTION shop.p05_validate_sku_search_term(term text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF term IS NULL THEN
        RETURN;
    END IF;

    IF octet_length(term) > 64
       OR term <> btrim(term)
       OR term ~ '[[:cntrl:]]' THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- ============================================================================
-- Batch operation authorization
-- ============================================================================

-- Validate batch operation limits. Medusa enforces size limits on batch
-- endpoints to prevent excessive writes in a single transaction.
--
-- Returns the validated limit (capped at maximum allowed).
CREATE FUNCTION shop.p05_validate_batch_limit(
    requested_limit integer,
    max_allowed integer DEFAULT 100
) RETURNS integer
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF requested_limit IS NULL OR requested_limit < 0 THEN
        RETURN 0;
    END IF;

    IF requested_limit > max_allowed THEN
        PERFORM shop.reject(400);
    END IF;

    RETURN requested_limit;
END $$;

-- Validate batch operation payload size. Ensures create/update/delete arrays
-- do not exceed the maximum allowed count.
CREATE FUNCTION shop.p05_validate_batch_payload(
    create_count integer,
    update_count integer,
    delete_count integer,
    max_total integer DEFAULT 100
) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    total integer;
BEGIN
    total := coalesce(create_count, 0) + coalesce(update_count, 0) + coalesce(delete_count, 0);

    IF total > max_total THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- ============================================================================
-- Inventory link authorization
-- ============================================================================

-- Validate that an inventory item belongs to the tenant before linking it
-- to a variant. Prevents cross-tenant inventory item reuse.
--
-- Medusa behavior: inventory items are tenant-scoped and cannot be shared
-- across tenants.
CREATE FUNCTION shop.p05_validate_inventory_item_tenant(
    t text,
    inventory_item_id text
) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (
        SELECT FROM public.inventory_item i
        WHERE i.id = inventory_item_id
          AND i.deleted_at IS NULL
          AND (i.metadata->>'tenant' = t OR i.metadata->>'tenant' IS NULL)
    ) THEN
        PERFORM shop.reject(404);
    END IF;
END $$;

-- Check if a variant has reservations that would prevent deletion or
-- inventory item removal. Returns true if reservations exist.
--
-- Medusa behavior (product.spec.ts declaration 68):
--   - DELETE product with reservation → 400 "Cannot remove following inventory
--     item(s) since they have reservations: [id]"
CREATE FUNCTION shop.p05_variant_has_reservations(
    t text,
    variant_id text
) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.stock_reservation r
        JOIN public.product_variant v ON v.id = variant_id
        WHERE r.inventory_item_id IN (
            SELECT vi.inventory_item_id
            FROM public.product_variant_inventory_item vi
            WHERE vi.variant_id = v.id AND vi.deleted_at IS NULL
        )
        AND r.deleted_at IS NULL
        AND r.quantity > 0
    )
$$;

-- ============================================================================
-- Option ranking validation
-- ============================================================================

-- Validate option rank assignments. Ensures ranks are non-negative integers
-- and do not exceed the maximum allowed rank.
--
-- Medusa behavior (product.spec.ts declarations 59-64):
--   - Ranks determine display order of options and values
--   - Global option value ranks can only be changed by updating the option itself
--   - Unlinked options cannot be ranked
CREATE FUNCTION shop.p05_validate_option_ranks(
    ranks jsonb
) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    key text;
    value jsonb;
BEGIN
    IF ranks IS NULL OR jsonb_typeof(ranks) <> 'object' THEN
        RETURN;
    END IF;

    FOR key, value IN SELECT * FROM jsonb_each(ranks) LOOP
        IF jsonb_typeof(value) IS DISTINCT FROM 'number'
           OR (value #>> '{}') !~ '^[0-9]{1,5}$' THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;
END $$;

-- ============================================================================
-- Permissions
-- ============================================================================

REVOKE EXECUTE ON FUNCTION
    shop.p05_validate_store_publishable_key(text,text),
    shop.p05_key_sales_channels(text,text),
    shop.p05_key_allows_channel(text,text,text),
    shop.p05_validate_sales_channels_in_key_scope(text,text,text[]),
    shop.p05_product_accessible_via_channels(text,text,text[]),
    shop.p05_product_sales_channels(text,text),
    shop.p05_can_import_products(text,text,boolean),
    shop.p05_can_export_products(text,text,boolean),
    shop.p05_record_import_start(text,text,text,bigint,text),
    shop.p05_record_import_confirm(text,text,integer,integer),
    shop.p05_record_export_start(text,text,jsonb),
    shop.p05_record_export_complete(text,text,text,integer),
    shop.p05_validate_sku_search_term(text),
    shop.p05_validate_batch_limit(integer,integer),
    shop.p05_validate_batch_payload(integer,integer,integer,integer),
    shop.p05_validate_inventory_item_tenant(text,text),
    shop.p05_variant_has_reservations(text,text),
    shop.p05_validate_option_ranks(jsonb)
FROM PUBLIC;

GRANT EXECUTE ON FUNCTION
    shop.p05_validate_store_publishable_key(text,text),
    shop.p05_key_sales_channels(text,text),
    shop.p05_key_allows_channel(text,text,text),
    shop.p05_validate_sales_channels_in_key_scope(text,text,text[]),
    shop.p05_product_accessible_via_channels(text,text,text[]),
    shop.p05_product_sales_channels(text,text),
    shop.p05_can_import_products(text,text,boolean),
    shop.p05_can_export_products(text,text,boolean),
    shop.p05_record_import_start(text,text,text,bigint,text),
    shop.p05_record_import_confirm(text,text,integer,integer),
    shop.p05_record_export_start(text,text,jsonb),
    shop.p05_record_export_complete(text,text,text,integer),
    shop.p05_validate_sku_search_term(text),
    shop.p05_validate_batch_limit(integer,integer),
    shop.p05_validate_batch_payload(integer,integer,integer,integer),
    shop.p05_validate_inventory_item_tenant(text,text),
    shop.p05_variant_has_reservations(text,text),
    shop.p05_validate_option_ranks(jsonb)
TO shop;
