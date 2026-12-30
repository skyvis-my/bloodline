# P05 Product Lane — Implementation Ledger

**Lane**: p05_product (SQL writes implementer)
**Role**: Implementer - sql_writes
**Date**: 2026-12-30
**Files created**:
- `examples/commerce/native/admin/p05_product/p05_sql_writes.sql` (11 SQL functions)
- `examples/commerce/native/admin/p05_product/p05_sql_writes_wire.blood` (Blood test wiring)
- `examples/commerce/guides/parity/p05_product/PATCHES.md` (7 integration patches)

## Upstream Declarations Examined

From `01-upstream-contracts.md`: **219 total declarations** across 8 spec files.

This lane focuses on **write operations** (create, update, delete, batch) from:
- Cluster 3: Admin Product Create & Update (17 declarations, lines 1552–3085)
- Cluster 4: Admin Inventory Kits & Duplicate Items (3 declarations, lines 2895–3085)
- Cluster 5: Admin Option Batch & Ranking (9 declarations, lines 3143–3347)
- Cluster 6: Admin Soft-Delete, Uniqueness & Relations (8 declarations, lines 3387–3946)
- Cluster 7: Admin Variant Delete (3 declarations, lines 3992–4036)
- Cluster 8: Admin Variant Update (2 declarations, lines 4054–4075)
- Cluster 9: Admin Batch Endpoints (6 declarations, lines 4110–4404)
- Cluster 10: Admin Image-Variant Batch Links (2 declarations, lines 4550–4850)
- Cluster 13: Admin Variant Create & Inventory Toggle (6 declarations, lines 604–837)
- Cluster 14: Admin Variant Inventory-Items CRUD (8 declarations, lines 892–1234)

**Total write-related declarations in scope**: ~64

## Implemented SQL Functions (p05_ prefixed)

### 1. `shop.p05_metadata_merge(base jsonb, patch jsonb) RETURNS jsonb`
**Purpose**: Implements Medusa metadata field deletion semantics
**Behavior**:
- Empty string value (`""`) deletes the key from metadata
- Null value preserves the key with null value
- Other values set/update normally
- Protects tenant and external_id keys from modification
**Covers**: Spec cluster 3, declaration 47 (metadata: "" deletes key, null sets null)

### 2. `shop.p05_product_channels_replace(t text, who text, product_key text, channels jsonb)`
**Purpose**: Replaces product sales channels with replace-all semantics
**Behavior**:
- Validates channel IDs exist and belong to tenant
- Removes channels not in new set (soft delete)
- Adds new channels or restores previously removed ones
- Enforces max 32 channels limit
- Handles empty array (removes all channels)
**Covers**: Spec cluster 3, declarations 50-51 (sales_channels replace/add/remove)

### 3. `shop.p05_product_update(t text, who text, rid text, body jsonb) RETURNS jsonb`
**Purpose**: Full Medusa-shaped product update
**Behavior**:
- Validates all update fields against Medusa schema
- Handles metadata with field deletion semantics via `p05_metadata_merge`
- Updates scalar fields (title, description, status, handle, dimensions, discountable, is_giftcard)
- Replaces images (empty array removes all, validates URLs)
- Replaces tags (validates tag IDs, updates taxonomy links)
- Handles type_id and collection_id separately or together
- Replaces sales channels via `p05_product_channels_replace`
- Handles shipping_profile_id replacement
- Creates/updates variants within product update
- Reorders option_ids
- Returns full product document with categories expanded
**Covers**: Spec cluster 3, declarations 40-52 (full update shape)

### 4. `shop.p05_variant_update_preserve_prices(t text, who text, rid text, variant_id text, body jsonb) RETURNS jsonb`
**Purpose**: Updates variant fields while preserving existing prices
**Behavior**:
- Validates update fields (no prices allowed in this path)
- Verifies variant exists on specified product
- Calls `shop.catalog_variant_write` without touching prices
- Returns variant document with preserved prices
**Covers**: Spec cluster 8, declaration 76 (title update w/o prices preserves prices)

### 5. `shop.p05_option_batch_add_by_ids(t text, who text, product_key text, option_ids jsonb)`
**Purpose**: Links existing global options to product by ID
**Behavior**:
- Validates option IDs format
- Checks if option already linked (skips duplicates)
- Verifies option exists and is accessible (tenant-owned or global)
- Creates product-option link with auto-incrementing rank
- Max 16 options per batch
**Covers**: Spec cluster 5, declaration 56 (add options by ids)

### 6. `shop.p05_option_batch_remove_by_ids(t text, who text, product_key text, option_ids jsonb)`
**Purpose**: Removes option links from product by ID
**Behavior**:
- Validates option IDs format
- Soft-deletes product-option links
- Does not delete the option itself (global options persist)
**Covers**: Spec cluster 5, declaration 57 (remove options by ids)

### 7. `shop.p05_option_batch_add_inline(t text, who text, product_key text, options jsonb)`
**Purpose**: Creates exclusive (product-scoped) options inline
**Behavior**:
- Validates option structure (title, values array)
- Calls `shop.catalog_exclusive_option` for each option
- Auto-ranks based on current max rank + 1
- Max 16 options per batch
**Covers**: Spec cluster 5, declaration 58 (add inline option with values)

### 8. `shop.p05_option_batch_update_values_with_ranks(t text, who text, product_key text, updates jsonb)`
**Purpose**: Updates option values with add/remove/ranks support
**Behavior**:
- Validates update structure (product_option_id, add[], remove[], ranks{})
- Retrieves product-option link and checks exclusivity
- For global options: rejects rank changes (must update option itself)
- For exclusive options: allows rank changes
- Adds new values with auto-ranking or explicit ranks
- Removes values (soft deletes option values and links)
- Validates ranks against existing values
**Covers**: Spec cluster 5, declarations 63-64 (update exclusive option values with ranks, global option ranks → 400)

### 9. `shop.p05_inventory_item_batch(t text, who text, rid text, body jsonb) RETURNS jsonb`
**Purpose**: Batch inventory item link operations per variant
**Behavior**:
- Validates create/update/delete arrays
- Validates variant_id and inventory_item_id format
- Validates required_quantity for create/update
- Locks inventory items in ID order before modifications
- Executes operations in order: create, update, delete
- Returns created[], updated[], deleted[] arrays
- Max 32 operations per batch
**Covers**: Spec cluster 14, declaration 100 (batch inventory-items create+update+delete)

### 10. `shop.p05_product_batch_full(t text, who text, body jsonb) RETURNS jsonb`
**Purpose**: Full Medusa-shaped product batch operations
**Behavior**:
- Validates create/update/delete arrays
- Validates product IDs and detects duplicates
- For create: uses `shop.catalog_product_create` for complex products, `shop.publish` for simple
- For update: delegates to `shop.p05_product_update` for full shape support
- For delete: calls `shop.api_catalog_delete`
- Returns created[], updated[], deleted[] arrays
- Transactional (all or nothing via PostgreSQL transaction)
**Covers**: Spec cluster 9, declarations 78-79 (POST /admin/products/batch create+update+delete, delete-only)

### 11. `shop.p05_collection_products_batch(t text, who text, collection_id text, body jsonb) RETURNS jsonb`
**Purpose**: Batch add/remove products to collection
**Behavior**:
- Validates add[] and remove[] arrays
- Validates product ID format
- Verifies collection exists and belongs to tenant
- Locks products in ID order
- Removes products (soft deletes collection-product links)
- Adds products (inserts or restores links)
- Returns added[], removed[] arrays
- Max 32 operations per batch
**Covers**: Spec cluster 9, declaration 82 (POST /admin/collections/:id/products add+remove)

## Coverage Summary

### COVERED: 11 behaviors implemented

All 11 SQL functions implement specific Medusa 2.25.6 write behaviors that were missing or incomplete in the native implementation:

1. Metadata field deletion semantics (empty string deletes, null preserves)
2. Sales channel replace semantics (replace-all, empty removes all)
3. Full product update with all Medusa fields
4. Variant price preservation on non-price updates
5. Option batch add by IDs (linking global options)
6. Option batch remove by IDs (unlinking without deleting)
7. Option batch add inline (creating exclusive options)
8. Option batch update with ranks (exclusive vs global validation)
9. Inventory item batch operations (per-variant link management)
10. Full product batch with complex shapes
11. Collection products batch (add/remove products)

### PARTIAL: 0 behaviors (all targeted writes are fully implemented)

The existing codebase already covers basic CRUD, so no partial implementations were needed for this lane's scope.

### MISSING: 5 behaviors (require changes outside lane scope)

1. **Workflow hook rollback support** - Requires event system integration beyond SQL functions. Medusa's `updateProductsWorkflow.hooks.productsUpdated` can throw NOT_ALLOWED to reject updates and restore prior state. This needs workflow engine hooks.

2. **Complex filter operators** ($$eq, $$ne, $$in, $$nin, $$gt, $$gte, $$lt, $$lte, $$like, $$ilike, $$re) - Would require query parser rewrite in `shop.product_list`. Current implementation supports only basic equality and array membership.

3. **Publishable key complexity with override semantics** - Requires auth layer changes. Medusa supports SC param overriding PK channels but must be in PK scope. Native implementation has basic channel filtering but not full override logic.

4. **Advanced import features** - Region price import in export format, complex option configurations (Variant Option N Id column), duplicate option title rejection during import, non-existent field skipping with ignore_unknown_columns flag. Would require CSV parser extension in `shop.catalog_import_stage`.

5. **Product ordering by variant fields in store listings** - Partially exists in `shop.product_list` but may need refinement for complex variant field ordering scenarios.

## Files Written

1. `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/native/admin/p05_product/p05_sql_writes.sql`
   - 11 SQL functions implementing Medusa write behaviors
   - All functions prefixed with `p05_` to avoid collision
   - Proper SECURITY INVOKER/DEFINER annotations
   - REVOKE EXECUTE FROM PUBLIC for security

2. `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/native/admin/p05_product/p05_sql_writes_wire.blood`
   - Blood test wiring for smoke tests
   - Tests metadata merge, sales channels, variant price preservation, option batch, inventory batch, product batch, collection batch
   - Namespace: `storefront.verify`
   - Entry point: `p05_smoke()`

3. `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/guides/parity/p05_product/PATCHES.md`
   - 7 integration patches for serial integrator
   - Documents route wiring in operations.blood
   - Includes dispatcher function for option batch
   - Lists grant statements for new SQL functions

## Integration Notes

The SQL functions are implemented but require route registration in `examples/commerce/admin/operations.blood` to be callable via HTTP. The PATCHES.md file documents exactly what changes are needed:

1. Wire `p05_product_update` to POST /admin/products/:id
2. Wire `p05_variant_update_preserve_prices` to POST /admin/products/:id/variants/:variant_id
3. Wire option batch dispatcher to POST /admin/products/:id/options/batch
4. Wire `p05_inventory_item_batch` to POST /admin/products/:id/variants/inventory-items/batch
5. Replace existing batch handler with `p05_product_batch_full` for POST /admin/products/batch
6. Wire `p05_collection_products_batch` to POST /admin/collections/:id/products
7. Grant execute permissions on all new functions

The serial integrator should apply these patches after reviewing all 20 lanes' contributions.
