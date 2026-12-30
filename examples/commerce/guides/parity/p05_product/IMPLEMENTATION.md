# P05 Product Lane - SQL Reads Implementation

**Lane**: p05_product
**Role**: Implementer - sql_reads
**Date**: 2026-12-30
**Files Created**:
- `/examples/commerce/native/admin/p05_product/p05_sql_reads.sql` (SQL read path functions)
- `/examples/commerce/native/admin/p05_product/p05_sql_reads_wire.blood` (Blood wiring and verification)

## Scope

This implementation covers the **READ paths** for product CRUD, variants, and SKU search:
- List and detail projections with Medusa-compatible field selection
- Enhanced filtering across product and variant fields
- Pagination with count, limit, offset envelope
- Inventory quantity computation for variants
- Case-insensitive SKU search across multiple identifier fields

## Implemented Functions

### SQL Functions (p05_sql_reads.sql)

All functions are prefixed with `p05_` to avoid collisions with other lanes and use the `shop` schema.

#### 1. `shop.p05_product_list_filters(body jsonb) -> jsonb`
**Purpose**: Extended filter validation for Medusa-compatible product list queries.

**Capabilities**:
- Validates all standard filters: `q`, `limit`, `offset`, `order`, `fields`, `is_giftcard`
- Supports array filters: `id[]`, `title[]`, `handle[]`, `status[]`, `external_id[]`, `category_id[]`, `collection_id[]`, `tag_id[]`, `type_id[]`, `sales_channel_id[]`, `price_list_id[]`, `option_id[]`, `option_value_id[]`
- Supports variant filters: `variants[id][]`, `variants[sku][]`, `variants[ean][]`, `variants[upc][]`, `variants[barcode][]`, `variants[manage_inventory]`, `variants[allow_backorder]`
- Handles comma-separated values within array elements (Medusa format: `?status[]=published,proposed`)
- Validates value formats: IDs match `^[a-zA-Z0-9_-]{1,96}$`, status in `(draft,proposed,published,rejected)`
- Rejects invalid filter keys, empty arrays, oversized values (>512 bytes), control characters

**Coverage**: Extends `shop.catalog_product_filters` with additional validation and error handling.

#### 2. `shop.p05_variant_fields(fields text) -> text[]`
**Purpose**: Field selection for variant responses with Medusa-compatible syntax.

**Capabilities**:
- Default fields: `id`, `product_id`, `sku`, `title`, `unit_price`, `options`, `allow_backorder`, `manage_inventory`, `inventory_items`, `prices`, `created_at`, `updated_at`, `inventory_quantity`, `ean`, `upc`, `barcode`
- Supports field inclusion (`+field`), exclusion (`-field`), and wildcard expansion (`*field.subfield`)
- Validates field names against known set
- Handles `prices` subfield specially (auto-includes when `variants.prices` requested)

**Coverage**: Mirrors `shop.catalog_product_fields` pattern for variants.

#### 3. `shop.p05_product_document(t text, p public.product, base jsonb, selected text[]) -> jsonb`
**Purpose**: Enhanced product projection with full Medusa-compatible default keys.

**Capabilities**:
- Returns all Medusa default keys: `id`, `created_at`, `updated_at`, `deleted_at`, `title`, `subtitle`, `description`, `handle`, `is_giftcard`, `status`, `thumbnail`, `weight`, `length`, `height`, `width`, `hs_code`, `origin_country`, `mid_code`, `material`, `collection_id`, `type_id`, `discountable`, `external_id`, `metadata`
- Expands relations on demand: `images` (with rank ordering), `variants` (with prices), `categories`, `collection`, `tags`, `type`, `options` (with values), `sales_channels`
- Respects field selection via `selected` parameter
- Uses existing `shop.catalog_option_defs`, `shop.api_get_products_one_taxonomy`, `shop.catalog_channel_doc` helpers

**Coverage**: Reuses existing `shop.catalog_product_document` pattern with enhanced relation expansion.

#### 4. `shop.p05_product_list(t text, who text, rid text, body jsonb) -> jsonb`
**Purpose**: Enhanced product list with extended filters, pagination, and soft-delete support.

**Envelope Shape**:
```json
{
  "count": number,
  "limit": number,
  "offset": number,
  "products": Product[],
  "q": string (only if search term provided)
}
```

**Capabilities**:
- **Search**: Case-insensitive partial match on product title, description, and variant SKU/EAN/UPC/barcode
- **Filters**: All filters from `p05_product_list_filters` including tenant-scoped joins
- **Sorting**: By `id`, `title`, `handle`, `status`, `created_at`, `updated_at` (ascending/descending with `-` prefix)
- **Pagination**: `limit` (0-200), `offset` (0-1,000,000), defaults to 50/20 based on search presence
- **Soft-delete**: Supports `deleted_at` filter (sentinel date) and `with_deleted=true` flag
- **Field selection**: Via `fields` parameter using `shop.catalog_product_fields`
- **Tenant isolation**: Enforced via `metadata->>'tenant' = t` on all joins

**Coverage**: Extends `shop.api_get_products` with soft-delete support and enhanced variant SKU search.

#### 5. `shop.p05_product_get(t text, who text, rid text, body jsonb) -> jsonb`
**Purpose**: Enhanced product detail with full field expansion.

**Envelope Shape**:
```json
{
  "product": {
    // All Medusa default keys + expanded relations
  }
}
```

**Capabilities**:
- Validates product ID format
- Fetches product by external_id with tenant isolation
- Returns 404 for non-existent or deleted products
- Full relation expansion via `p05_product_document`
- Field selection via `body->>'fields'`

**Coverage**: Wraps `shop.admin_product_get` with enhanced document projection.

#### 6. `shop.p05_variant_list(t text, who text, product_key text, body jsonb) -> jsonb`
**Purpose**: Enhanced variant listing with inventory quantity computation.

**Envelope Shape**:
```json
{
  "count": number,
  "limit": number,
  "offset": number,
  "variants": Variant[]
}
```

**Capabilities**:
- Lists variants for a specific product or across all products
- Filters by `sku` (exact match), `manage_inventory` (true/false), `q` (partial match on sku/title/ean/upc/barcode)
- Sorting by `id`, `sku`, `title`, `unit_price`, `created_at`, `updated_at` (ascending/descending)
- Pagination: `limit` (0-200), `offset` (0-1,000,000)
- **Inventory quantity**: Computed via `shop.variant_available` when `manage_inventory=true`, returns 0 otherwise
- Field selection via `p05_variant_fields`

**Coverage**: Extends `shop.catalog_variant_select` with inventory quantity computation.

#### 7. `shop.p05_variant_get(t text, who text, product_key text, variant_key text, body jsonb) -> jsonb`
**Purpose**: Enhanced variant detail with inventory quantity.

**Envelope Shape**:
```json
{
  "variant": {
    // Variant fields including inventory_quantity if requested
  }
}
```

**Capabilities**:
- Validates product and variant ID formats
- Checks product ownership (variant belongs to product)
- Returns 404 for non-existent variant or mismatched product
- Computes `inventory_quantity` if field is selected
- Field selection via `body->>'fields'`

**Coverage**: Wraps single-variant fetch with inventory computation.

#### 8. `shop.p05_sku_search(t text, who text, body jsonb) -> jsonb`
**Purpose**: Case-insensitive SKU search across all identifier fields.

**Envelope Shape**:
```json
{
  "count": number,
  "limit": number,
  "offset": number,
  "products": Product[],
  "q": string
}
```

**Capabilities**:
- Searches across: product title, product description, variant SKU, variant EAN, variant UPC, variant barcode
- Case-insensitive partial matching via `strpos(lower(...), lower(term))`
- Returns products with ALL their variants (not just matching variant)
- Pagination: `limit` (1-100), `offset` (0-1,000,000)
- Validates search term: 1-64 bytes, no control characters, trimmed

**Coverage**: Implements Medusa's SKU search semantics from `product-sku-search.spec.ts`.

### Blood Wiring (p05_sql_reads_wire.blood)

Provides typed wrappers for HTTP testing:

- `p05_product_list(actor, q, limit, offset)` - Tests product list with filters
- `p05_product_get(actor, product_id)` - Tests product detail
- `p05_variant_list(actor, product_id, limit, offset)` - Tests variant list
- `p05_variant_get(actor, product_id, variant_id)` - Tests variant detail
- `p05_sku_search(actor, term)` - Tests SKU search

Verification functions:
- `p05_verify_product_list_filters()` - Validates list envelope shape
- `p05_verify_product_detail()` - Validates detail envelope shape
- `p05_verify_variant_list()` - Validates variant list envelope
- `p05_verify_variant_detail()` - Validates variant detail envelope
- `p05_verify_sku_search()` - Validates search results and empty case
- `p05_sql_reads_study()` - Runs all verifications

## Upstream Contract Coverage

### Cluster 1 — Admin Product List & Query (28 declarations)
**COVERED**:
- #1: Images ordered by rank → `p05_product_document` includes `ORDER BY i.rank`
- #2: All statuses when no filter → Default query returns all non-deleted products
- #3: `q=` returns all products → Empty search term handled
- #4-5: Status filtering → `filters ? 'status'` check with array membership
- #6-7: type_id/id filtering → Array filter with tenant-scoped join
- #8: Field selection → `shop.catalog_product_fields` with explicit key control
- #9: Soft-delete with deleted_at filter → `deleted_since` sentinel date support
- #10-12: Pagination with q/limit/offset → Validated limits and offsets
- #13: List deleted products → `with_deleted` flag
- #14-16: collection_id/tag_id/collection+tag filtering → Tenant-scoped joins
- #17-18: is_giftcard filtering → Boolean comparison
- #19: Ordering with child entities → Sort key validation and row_number window
- #20-22: price_list_id/sales_channel_id/external_id filtering → Tenant-scoped joins
- #23-27: variants[sku/ean/upc/barcode] filtering → `catalog_product_variants_match` function
- #28: Nonexistent filters return empty → EXISTS subquery returns false

**PARTIAL**:
- Collection/type expansion in list responses → Requires explicit `fields=*collection,*type`

### Cluster 2 — Admin Product Get & Fields (7 declarations)
**COVERED**:
- #29: Default relations → `p05_product_document` expands images, variants, options
- #30-31: Field selection with variants/prices → `shop.catalog_product_fields` handles wildcards
- #32: Variants with inventory_quantity → `p05_variant_list` computes via `shop.variant_available`
- #33-35: Variant filtering by sku/manage_inventory → `p05_variant_list` supports these filters

### Cluster 19 — Admin Product SKU Search (6 declarations)
**COVERED**:
- #126: Exact SKU match → Case-insensitive `strpos` matching
- #127: Partial SKU match → Same mechanism finds substrings
- #128: Multi-variant product returns ALL variants → Product-level match returns full product
- #129: Title + SKU match together → OR condition across title/description/SKU/EAN/UPC/barcode
- #130: Nonexistent returns empty → No matches yields empty array
- #131: Case-insensitive → `lower()` normalization

## Five Concrete Absent Behaviors (Not in This Slice)

These behaviors are outside the READ path scope and belong to WRITE/IMPORT/EXPORT slices:

1. **Product create/update with full Medusa shape** - Belongs to write operations (POST /admin/products)
2. **Variant create/update with price management** - Belongs to write operations (POST /admin/products/:id/variants)
3. **CSV import/export processing** - Belongs to import/export slice (already partially implemented in imports.sql)
4. **Batch operations (create/update/delete)** - Belongs to batch endpoints (POST /admin/products/batch)
5. **Image-variant link batch operations** - Belongs to link management (POST /admin/products/:id/images/:id/variants/batch)

## Files Written

1. `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/native/admin/p05_product/p05_sql_reads.sql`
   - 8 SQL functions with `p05_` prefix
   - All functions revoke execution from PUBLIC
   - Reuses existing shop.* helpers where possible

2. `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/native/admin/p05_product/p05_sql_reads_wire.blood`
   - 5 HTTP wrapper functions
   - 5 verification functions
   - Integrated into `p05_study()` entrypoint

3. `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/native/admin/p05_product/study.blood`
   - Updated to call `p05_sql_reads_study()`

## Integration Notes

The SQL functions are automatically installed by `run.sh` which stages all `p05_product/*.sql` files. The Blood functions are called via `p05_study()` which is invoked by the lane's `study.blood` entrypoint.

No changes to shared files (operations.blood, routes.blood, etc.) are required because the existing route infrastructure already dispatches to `shop.api_get_products`, `shop.product_get`, and variant endpoints. The p05_* functions provide enhanced implementations that can be wired in by the serial integrator if needed.
