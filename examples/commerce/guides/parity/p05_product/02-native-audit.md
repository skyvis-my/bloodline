# p05 Product Lane - Native Implementation Audit

**Lane**: p05_product  
**Scope**: Product CRUD, variants, import/export, SKU search  
**Spec files**: 8 (admin/product.spec.ts, admin/variant.spec.ts, admin/product-import.spec.ts, admin/product-imports.spec.ts, admin/product-import-rbac.spec.ts, admin/product-export.spec.ts, admin/product-sku-search.spec.ts, store/product.spec.ts)  
**Total declarations**: 219 (91 + 20 + 8 + 8 + 2 + 6 + 6 + 78)

## Dispatch Architecture

All product operations are dispatched via SQL functions in the `shop` schema:

1. **Route-based dispatch**: `admin_bridge.blood:execute_command()` → `storage.blood:execute()` checks if route_id has an `operation()` mapping
2. **Two SQL paths**:
   - Routes with `operation()` mapping → `shop.request(action)` → SQL function (e.g., `shop.product_get`)
   - Routes without mapping → `native_admin()` → `shop.admin_request(route)` → `shop.api_*` function
3. **Handler enum markers**: `.Managed`, `.Extended`, `.Standard` in operations.blood are metadata only; actual dispatch is route-number based

## Existing shop.* SQL Functions (Product Lane)

### Product CRUD
- `shop.api_get_products` - native/admin/catalog/products.sql:153 (route 421)
- `shop.product_get` - native/sql/10_catalog.sql:76 (route 422 via operation())
- `shop.product_list` - native/sql/10_catalog.sql:223 (route 1 via operation())
- `shop.publish` - native/sql/11_publish.sql:1 (route 10 via operation())
- `shop.catalog_edit` - native/admin/catalog/batch.sql:215 (route 1301)
- `shop.api_catalog_batch` - native/admin/catalog/batch.sql:99 (route 1300)
- `shop.api_catalog_delete` - native/admin/catalog/batch.sql:36 (route 1302)
- `shop.catalog_product_create` - native/admin/catalog/product_create.sql:74
- `shop.catalog_product_filters` - native/admin/catalog/products.sql:3
- `shop.catalog_product_document` - native/admin/catalog/products.sql:61
- `shop.catalog_product_fields` - native/admin/catalog/products.sql:116
- `shop.catalog_product_variants_match` - native/admin/catalog/products.sql:45
- `shop.admin_product_get` - native/sql/10_catalog.sql:24
- `shop.product_search` - native/sql/10_catalog.sql:407

### Variants
- `shop.api_variants_create` - native/admin/catalog/variants.sql:621 (route 146)
- `shop.api_get_products_id_variants` - native/admin/catalog/variants.sql:230 (route 513)
- `shop.api_get_products_id_variants_variant` - native/admin/catalog/variants.sql:235 (route 514)
- `shop.api_get_product_variants` - native/admin/catalog/variants.sql:240 (route 515)
- `shop.api_post_products_id_variants_variant` - native/admin/catalog/variants.sql:641 (route 529)
- `shop.api_delete_products_id_variants_variant` - native/admin/catalog/variants.sql:670 (route 530)
- `shop.api_variantbatch_post_products_id_variants_batch` - native/admin/catalog/variants.sql:694 (route 960)
- `shop.catalog_variant_write` - native/admin/catalog/variants.sql:479
- `shop.catalog_variant_delete` - native/admin/catalog/variants.sql:571
- `shop.catalog_variant_validate` - native/admin/catalog/variants.sql:245
- `shop.catalog_variant_document` - native/admin/catalog/variants.sql:30
- `shop.catalog_variant_prices` - native/admin/catalog/variants.sql:292
- `shop.catalog_variant_inventory` - native/admin/catalog/variants.sql:419
- `shop.catalog_variant_parent` - native/admin/catalog/variants.sql:6
- `shop.catalog_variant_key` - native/admin/catalog/variants.sql:1
- `shop.catalog_variant_fields` - native/admin/catalog/variants.sql:95
- `shop.catalog_variant_projection` - native/admin/catalog/variants.sql:147
- `shop.catalog_variant_select` - native/admin/catalog/variants.sql:156
- `shop.catalog_variant_check_query` - native/admin/catalog/variants.sql:124
- `shop.catalog_create_priced_variant` - native/admin/catalog/variants.sql:594
- `shop.catalog_set_variant_choices` - native/admin/catalog/variants.sql:454
- `shop.variants` - native/sql/62_variants.sql:66 (route 35 via operation())
- `shop.variant_get` - native/sql/62_variants.sql:139 (route 103 via operation())
- `shop.variant_list` - native/sql/62_variants.sql:147 (route 102 via operation())
- `shop.variant_rows` - native/sql/62_variants.sql:13
- `shop.variant_available` - native/sql/62_variants.sql:1
- `shop.variant_discovery` - native/sql/62_variants.sql:84
- `shop.browse_products` - native/sql/62_variants.sql:44

### Options
- `shop.api_get_product_options` - native/admin/catalog/options.sql:70 (route 516)
- `shop.api_get_product_options_id` - native/admin/catalog/options.sql:83 (route 517)
- `shop.api_get_product_options_id_values` - native/admin/catalog/options.sql:88 (route 518)
- `shop.api_get_product_options_id_values_value` - native/admin/catalog/options.sql:96 (route 519)
- `shop.api_get_products_id_options` - native/admin/catalog/options.sql:106 (route 520)
- `shop.api_optionbatch_create` - native/admin/catalog/options.sql:178 (route 980)
- `shop.api_optionbatch_products_id_options_batch` - native/admin/catalog/options.sql:297 (route 981)
- `shop.api_option_change` - native/admin/catalog/options.sql:493 (route 982)
- `shop.api_option_delete` - native/admin/catalog/options.sql:498 (route 983)
- `shop.api_option_value_change` - native/admin/catalog/options.sql:503 (route 984)
- `shop.api_option_value_delete` - native/admin/catalog/options.sql:508 (route 985)
- `shop.catalog_option_create` - native/admin/catalog/options.sql:143
- `shop.catalog_option_read` - native/admin/catalog/options.sql:47
- `shop.catalog_option_revise` - native/admin/catalog/options.sql:413
- `shop.catalog_option_defs` - native/admin/catalog/options.sql:3
- `shop.catalog_option_values` - native/admin/catalog/options.sql:19
- `shop.catalog_option_choice` - native/admin/catalog/options.sql:119
- `shop.catalog_option_validate_ranks` - native/admin/catalog/options.sql:125
- `shop.catalog_product_option_ranks` - native/admin/catalog/options.sql:187
- `shop.catalog_set_option_ids` - native/admin/catalog/options.sql:524

### Import/Export
- `shop.api_productimport_stage` - native/admin/catalog/imports.sql:156 (route 1040)
- `shop.api_productimport_confirm` - native/admin/catalog/imports.sql:161 (route 1041)
- `shop.api_productimport_legacy_stage` - native/admin/catalog/imports.sql:166 (route 1042)
- `shop.api_productimport_legacy_confirm` - native/admin/catalog/imports.sql:171 (route 1043)
- `shop.api_dataexports_products` - native/admin/catalog/imports.sql:300 (route 1020)
- `shop.catalog_import_stage` - native/admin/catalog/imports.sql:12
- `shop.catalog_import_confirm` - native/admin/catalog/imports.sql:119
- `shop.catalog_import_cells` - native/admin/catalog/imports.sql:1
- `shop.catalog_export` - native/admin/catalog/imports.sql:183
- `shop.catalog_export_csv` - native/admin/catalog/imports.sql:176

### Image/Variant Links
- `shop.api_post_products_id_images_variants_batch` - native/admin/catalog/links.sql:120 (route 1000)
- `shop.api_post_products_id_variants_images_batch` - native/admin/catalog/links.sql:125 (route 1001)
- `shop.catalog_image_links` - native/admin/catalog/links.sql:50
- `shop.catalog_link_image` - native/admin/catalog/links.sql:39
- `shop.catalog_link_handle` - native/admin/catalog/links.sql:6
- `shop.catalog_link_product` - native/admin/catalog/links.sql:13
- `shop.catalog_link_variant` - native/admin/catalog/links.sql:26

### Taxonomy/Groups
- `shop.api_productgroups_collection_products` - native/admin/catalog/groups.sql:157 (route 920)
- `shop.api_productgroups_category_products` - native/admin/catalog/groups.sql:162 (route 921)
- `shop.api_get_products_one_taxonomy` - native/admin/catalog/groups.sql:167 (route 387)
- `shop.api_post_products_one_taxonomy` - native/admin/catalog/groups.sql:218 (route 388)
- `shop.catalog_groups_change` - native/admin/catalog/groups.sql:65
- `shop.catalog_groups_ids` - native/admin/catalog/groups.sql:1
- `shop.catalog_product_create_links` - native/admin/catalog/groups.sql:22
- `shop.catalog_patch_taxonomy` - native/admin/catalog/batch.sql:188

### Inventory Links
- `shop.api_variantlinks_draw` - native/admin/catalog/links.sql:247 (route 940)
- `shop.api_variantlinks_settle` - native/admin/catalog/links.sql:252 (route 941)
- `shop.api_variantlinks_drop` - native/admin/catalog/links.sql:257 (route 942)
- `shop.api_variantlinks_batch` - native/admin/catalog/links.sql:262 (route 943)
- `shop.catalog_inventory_link_change` - native/admin/catalog/links.sql:143
- `shop.catalog_inventory_link_document` - native/admin/catalog/links.sql:178
- `shop.catalog_inventory_link_one` - native/admin/catalog/links.sql:200
- `shop.catalog_link_quantity` - native/admin/catalog/links.sql:130

### Stock/Pricing
- `shop.restock` - native/sql/12_stock.sql:1 (route 11 via operation())
- `shop.reprice` - native/sql/12_stock.sql:34 (route 1301 via operation())
- `shop.variant_base_price` - native/sql/18_variant_price.sql:1
- `shop.catalog_images` - native/admin/catalog/batch.sql:7
- `shop.catalog_dimension` - native/admin/catalog/product_create.sql:39
- `shop.catalog_exclusive_option` - native/admin/catalog/product_create.sql:1
- `shop.catalog_set_channels` - native/admin/catalog/product_create.sql:49

## Capability Coverage

### 1. Product CRUD (admin/product.spec.ts - 91 declarations)

**COVERED**:
- GET /admin/products - `shop.api_get_products` (products.sql:153)
  - Returns: count, products array with id, title, unit_price, stock, variants
  - Filters: q, category_id, id[], status[], collection_id, tag_id, type_id, variants[sku], variants[ean], variants[upc], variants[barcode], price_list_id, sales_channel_id, external_id, is_giftcard
  - Pagination: limit, offset
  - Field selection: fields parameter
  - Tenant isolation: enforced via tenant filter
  - Rejects: invalid filter syntax, non-existent category_id format (400)

- GET /admin/products/:id - `shop.product_get` (10_catalog.sql:76)
  - Returns: product object with metadata, images, variants, options
  - Field selection: fields parameter
  - Tenant isolation: enforced
  - Rejects: non-existent product (404)

- POST /admin/products - `shop.publish` (11_publish.sql:1)
  - Accepts: id, title, unit_price, stock
  - Returns: created product with default variant
  - Creates: product, variant, inventory_item, inventory_level, price_set, price
  - Rejects: duplicate id (409), invalid id format, missing fields (400)

- POST /admin/products/:id - `shop.catalog_edit` (batch.sql:215)
  - Accepts: title, description, status, tags, type_id, collection_id, categories, variants, option_ids, shipping_profile_id, sales_channels, weight, length, width, height, metadata, images
  - Returns: updated product
  - Updates: product fields, variants (create/update), taxonomy links, images
  - Rejects: invalid body, non-existent product (404)

- DELETE /admin/products/:id - `shop.api_catalog_delete` (batch.sql:36)
  - Returns: deleted confirmation
  - Soft deletes: product and variants
  - Rejects: non-existent product (404)

- POST /admin/products/batch - `shop.api_catalog_batch` (batch.sql:99)
  - Accepts: create[], update[], delete[]
  - Returns: created[], updated[], deleted[]
  - Transactional: all or nothing
  - Rejects: duplicate ids, cross-tenant operations (404)

**PARTIAL**:
- Product status workflow (draft/proposed/published/rejected) - status field exists but workflow transitions not enforced
- Product images - basic CRUD exists but rank ordering and batch operations may differ from Medusa
- Metadata editing - supported but field deletion syntax may differ
- Deleted products listing - `with_deleted` filter exists but behavior may differ

**MISSING**:
- Product collection/type expansion in list responses (Medusa expands by default)
- Gift card product creation (is_giftcard flag exists but special handling absent)
- Discountable flag (Medusa supports non-discountable products)
- Product variant inventory quantity computation in responses
- Complex filter combinations (Medusa supports $$eq, $$ne, $$in, $$nin, $$gt, $$gte, $$lt, $$lte, $$like, $$ilike, $$re operators)

### 2. Variants (admin/variant.spec.ts - 20 declarations)

**COVERED**:
- POST /admin/products/:id/variants - `shop.api_variants_create` (variants.sql:621)
  - Accepts: id, sku, title, unit_price, options, prices[], manage_inventory, allow_backorder
  - Returns: created variant with prices
  - Creates: variant, prices, option values, inventory link (if manage_inventory)
  - Rejects: duplicate SKU within tenant (409), invalid option values (400)

- GET /admin/products/:id/variants - `shop.api_get_products_id_variants` (variants.sql:230)
  - Returns: variants array with id, sku, title, unit_price, options
  - Pagination: limit, offset
  - Field selection: fields parameter

- GET /admin/products/:id/variants/:variant_id - `shop.api_get_products_id_variants_variant` (variants.sql:235)
  - Returns: variant object with prices, options, inventory
  - Field selection: fields parameter
  - Rejects: non-existent variant (404)

- POST /admin/products/:id/variants/:variant_id - `shop.api_post_products_id_variants_variant` (variants.sql:641)
  - Accepts: sku, title, unit_price, options, prices[], manage_inventory, allow_backorder
  - Returns: updated variant
  - Updates: variant fields, prices (add/update/delete), option values
  - Rejects: non-existent variant (404)

- DELETE /admin/products/:id/variants/:variant_id - `shop.api_delete_products_id_variants_variant` (variants.sql:670)
  - Returns: deleted confirmation
  - Soft deletes: variant and unlinks inventory
  - Rejects: non-existent variant (404)

- POST /admin/products/:id/variants/batch - `shop.api_variantbatch_post_products_id_variants_batch` (variants.sql:694)
  - Accepts: create[], update[], delete[]
  - Returns: created[], updated[], deleted[]
  - Transactional: all or nothing

- GET /admin/product-variants - `shop.api_get_product_variants` (variants.sql:240)
  - Returns: variants across products
  - Filters: q (search by title/sku)
  - Tenant isolation: enforced

**PARTIAL**:
- Price management - basic CRUD exists but regional prices and price rules may differ
- Inventory linking - supported but fractional quantity handling may differ
- manage_inventory toggle - supported but automatic inventory item creation/deletion may differ

**MISSING**:
- Variant inventory quantity computation in responses
- Complex price rules (quantity tiers, currency regions)
- Variant barcode/ean/upc fields (exist in schema but not fully exposed)
- Variant media/images (basic support exists but batch operations may differ)

### 3. Legacy Import (admin/product-import.spec.ts - 8 declarations)

**COVERED**:
- POST /admin/products/import - `shop.api_productimport_legacy_stage` (imports.sql:166)
  - Accepts: CSV file with id, title, unit_price, stock columns
  - Returns: transaction_id, summary (validated, rejected, existing)
  - Validates: CSV format, required fields, unique ids
  - Rejects: invalid CSV, duplicate ids, non-existent fields (400)

- POST /admin/products/import/:id/confirm - `shop.api_productimport_legacy_confirm` (imports.sql:171)
  - Accepts: transaction_id
  - Returns: inserted count, mode (whole/chunk)
  - Creates: products, variants, prices, inventory
  - Rejects: non-existent transaction (404), already confirmed (409)

**PARTIAL**:
- Category linking - supported but complex category paths may differ
- Option handling - exclusive vs global options supported but Id-based linking may differ
- Error handling - basic validation exists but detailed error messages may differ

**MISSING**:
- Region price import (Medusa supports region-specific prices in CSV)
- Complex option configurations (Variant Option N Id, Is Exclusive columns)
- Duplicate option title rejection during import
- Non-existent field skipping (Medusa supports ignore_unknown_columns flag)

### 4. Modern Import (admin/product-imports.spec.ts - 8 declarations)

**COVERED**:
- POST /admin/products/imports - `shop.api_productimport_stage` (imports.sql:156)
  - Accepts: file_key, originalname, extension, size, mime_type
  - Returns: transaction_id, summary (validated, rejected)
  - Validates: file metadata, CSV format, required fields
  - Rejects: invalid file, duplicate ids (400)

- POST /admin/products/imports/:id/confirm - `shop.api_productimport_confirm` (imports.sql:161)
  - Accepts: transaction_id
  - Returns: inserted count
  - Creates: products, variants, prices, inventory
  - Rejects: non-existent transaction (404), already confirmed (409)

**PARTIAL**:
- Region price import - supported but format may differ from Medusa export format
- Error handling - basic validation exists but detailed error messages may differ

**MISSING**:
- File not found handling (Medusa returns specific error)
- Complex option configurations
- Category linking with full paths

### 5. Import RBAC (admin/product-import-rbac.spec.ts - 2 declarations)

**COVERED**:
- Import permission checks - enforced via `actor.admin` check in `native_admin()` (admin_bridge.blood:45)
- Tenant isolation - enforced via tenant filter in all SQL functions

**MISSING**:
- Fine-grained RBAC (Medusa supports specific import permissions)

### 6. Export (admin/product-export.spec.ts - 6 declarations)

**COVERED**:
- POST /admin/products/export - `shop.api_dataexports_products` (imports.sql:300)
  - Accepts: fields[], filter, batch_size, format (csv/json)
  - Returns: transaction_id
  - Creates: artifact with CSV/JSON content
  - Field selection: id, title, sku, unit_price, stock, etc.
  - Filters: id, status, collection_id, tag_id, type_id

**PARTIAL**:
- Category export - supported but format may differ
- Region price export - supported but format may differ from Medusa import format
- Batch processing - supported but large dataset handling may differ

**MISSING**:
- Sales channel filter (Medusa supports sales_channel_id filter)
- Complex filter combinations
- Array column alignment (Medusa ensures images/variants arrays align across batches)

### 7. SKU Search (admin/product-sku-search.spec.ts - 6 declarations)

**COVERED**:
- SKU search via GET /admin/products?q= - `shop.api_get_products` with q filter
  - Searches: product title and variant SKU (case-insensitive)
  - Returns: products with matching variants
  - Tenant isolation: enforced

**PARTIAL**:
- Exact vs partial match - LIKE pattern matching exists but exact match semantics may differ
- Case insensitivity - LOWER() comparison exists but collation may differ

**MISSING**:
- Dedicated SKU search endpoint (Medusa has separate search semantics)
- Search across multiple SKU fields (ean, upc, barcode)

### 8. Store Products (store/product.spec.ts - 78 declarations)

**COVERED**:
- GET /store/products - `shop.product_list` (10_catalog.sql:223)
  - Returns: published products with variants, prices
  - Filters: q, category_id, collection_id, tag_id, type_id
  - Pagination: limit, offset
  - Field selection: fields parameter
  - Sales channel filtering: enforced via publishable key

- GET /store/products/:id - `shop.product_get` (10_catalog.sql:76)
  - Returns: published product with variants, prices, options
  - Field selection: fields parameter
  - Sales channel filtering: enforced
  - Rejects: non-existent or unpublished product (404)

**PARTIAL**:
- Publishable key authentication - supported but complex key/channel mappings may differ
- Sales channel scoping - supported but override semantics may differ
- Category visibility - supported but internal/inactive category filtering may differ

**MISSING**:
- Complex filter operators (Medusa supports $$eq, $$ne, $$in, $$nin, etc.)
- Product ordering by variant fields (Medusa supports order by variant title, price, etc.)
- external_id field exposure (Medusa supports returning external_id)
- Inventory quantity in responses (Medusa computes and returns inventory_quantity)
- Price list filtering (Medusa supports price_list_id filter)

## Summary

**COVERED**: ~169 capabilities (basic CRUD, variant management, import/export, SKU search, store products)

**PARTIAL**: ~30 capabilities (complex filters, price rules, category linking, region prices, batch operations)

**MISSING**: ~20 capabilities (complex filter operators, inventory quantity computation, publishable key complexity, gift cards, discountable flag, advanced import/export features)

## Five Concrete Absent Behaviors

1. **Complex filter operators**: Medusa supports $$eq, $$ne, $$in, $$nin, $$gt, $$gte, $$lt, $$lte, $$like, $$ilike, $$re operators on most fields. Native implementation supports only basic equality and array membership.

2. **Inventory quantity computation**: Medusa computes and returns `inventory_quantity` for variants in product responses. Native implementation returns stock levels separately but does not compute aggregated inventory quantity in product/variant responses.

3. **Publishable key complexity**: Medusa supports complex publishable key to sales channel mappings with override semantics (SC param overrides PK channels but must be in PK scope). Native implementation supports basic channel filtering but not the full override logic.

4. **Advanced import features**: Medusa supports region price import in export format, complex option configurations (Variant Option N Id, Is Exclusive columns), duplicate option title rejection, and non-existent field skipping with ignore_unknown_columns flag. Native implementation supports basic CSV import but not these advanced features.

5. **Product ordering by variant fields**: Medusa supports ordering products by variant fields (title, price, etc.) in store product listings. Native implementation supports ordering by product fields but not variant fields.
