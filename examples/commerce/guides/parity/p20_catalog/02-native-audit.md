# p20 Catalog: Native Implementation Audit

## Scope

Collections, product categories, tags, types, variants, options and option values.
Upstream specs: collection/admin, collection/store, product-category/admin, product-category/store, product-tag/admin, product-tag/store, product-type/admin, product-type/store, product-variant/store, product-option, product-option-translation.
Approximately 99 upstream declarations across 11 spec files.

---

## Admin Collections

| Capability | Status | File & Line | Notes |
|---|---|---|---|
| POST /admin/collections (create) | COVERED | `native/admin/catalog/taxonomy.sql:518` (`shop.api_taxonomy_createcollection`) | Accepts title, handle, external_id. Returns {collection: {id, title, handle, external_id, created_at, updated_at, metadata}}. Tenant-scoped. |
| GET /admin/collections (list) | COVERED | `native/admin/catalog/taxonomy.sql:523` (`shop.api_get_collections` -> `shop.admin_taxonomy_page`) | Supports q, limit, offset, external_id, title filters. Returns paginated list with count. |
| GET /admin/collections/:id (detail) | COVERED | `native/admin/catalog/taxonomy.sql:528` (`shop.api_get_collections_one` -> `shop.admin_taxonomy_detail`) | Returns collection document. Supports fields=*products expansion. |
| POST /admin/collections/:id (update) | COVERED | `native/admin/catalog/taxonomy.sql:533` (`shop.api_post_collections_one` -> `shop.admin_taxonomy_write`) | Accepts title, handle, external_id. Preserves products on update when fields=*products. |
| DELETE /admin/collections/:id | COVERED | `native/admin/catalog/taxonomy.sql:538` (`shop.api_delete_collections_one` -> `shop.admin_taxonomy_remove`) | Returns {id, object: "collection", deleted: true}. Refuses when products are linked (409). |
| POST /admin/collections/:id/products | COVERED | `native/admin/catalog/groups.sql` (product membership) | Add/remove products. Tested in `catalog_groups_study` (groups.blood:7-68). |
| Tenant isolation | COVERED | taxonomy.sql:411-413 | Tenant-qualified IDs, cross-tenant requests return 404. |
| Auth denial (shopper) | COVERED | `native/admin/catalog/taxonomy.blood:42` | alice POST returns 403. |

## Admin Product Categories

| Capability | Status | File & Line | Notes |
|---|---|---|---|
| POST /admin/product-categories (create) | COVERED | `taxonomy.sql:543` (`shop.api_taxonomy_createcategory` -> `shop.admin_taxonomy_category_write`) | Accepts name, description, handle, parent_category_id, rank, is_active, is_internal, external_id, metadata. Cycle detection, unique name check, rank placement. |
| GET /admin/product-categories (list) | COVERED | `taxonomy.sql:548` (`shop.api_get_product_categories` -> `shop.admin_taxonomy_category_page`) | Supports q, limit, offset, order, handle, external_id, parent_category_id, is_internal, is_active, include_descendants_tree, include_ancestors_tree. |
| GET /admin/product-categories/:id | COVERED | `taxonomy.sql:553` (`shop.api_get_product_categories_one`) | Returns category with optional children tree and ancestor chain. |
| POST /admin/product-categories/:id (update) | COVERED | `taxonomy.sql:558` (`shop.api_post_product_categories_one` -> `shop.admin_taxonomy_category_write`) | Supports reparenting, rank updates, metadata, is_active, is_internal. Sibling reindex on reparent. |
| DELETE /admin/product-categories/:id | COVERED | `taxonomy.sql:563` (`shop.api_delete_product_categories_one` -> `shop.admin_taxonomy_remove`) | Refuses when children exist (409). Cleans product links. Reindexes siblings. |
| POST /admin/product-categories/:id/products | COVERED | `native/admin/catalog/groups.sql` | Add/remove products from category. |
| Tree operations | COVERED | `taxonomy.sql:13-42` (ancestors, branch) | Recursive descendants/ancestors with depth limit (32), node count bound (256). |
| Rank management | COVERED | `taxonomy.sql:154-176` (`shop.admin_taxonomy_reindex`) | Sibling reordering on create, update, delete. |

## Admin Product Tags

| Capability | Status | File & Line | Notes |
|---|---|---|---|
| POST /admin/product-tags (create) | COVERED | `taxonomy.sql:568` (`shop.api_taxonomy_createtag` -> `shop.admin_taxonomy_write`) | Accepts value, external_id. |
| GET /admin/product-tags (list) | COVERED | `taxonomy.sql:573` (`shop.api_get_product_tags` -> `shop.admin_taxonomy_page`) | Supports q, limit, offset, external_id, fields. |
| GET /admin/product-tags/:id | COVERED | `taxonomy.sql:578` (`shop.api_get_product_tags_one`) | Returns tag document. |
| POST /admin/product-tags/:id (update) | COVERED | `taxonomy.sql:583` (`shop.api_post_product_tags_one`) | Accepts value, external_id. |
| DELETE /admin/product-tags/:id | COVERED | `taxonomy.sql:588` (`shop.api_delete_product_tags_one`) | Cleans product_tag links. |

## Admin Product Types

| Capability | Status | File & Line | Notes |
|---|---|---|---|
| POST /admin/product-types (create) | COVERED | `taxonomy.sql:593` (`shop.api_taxonomy_createtype` -> `shop.admin_taxonomy_write`) | Accepts value, description (stored as _shop_description in metadata), external_id. |
| GET /admin/product-types (list) | COVERED | `taxonomy.sql:598` (`shop.api_get_product_types` -> `shop.admin_taxonomy_page`) | Supports q, limit, offset, external_id, fields. |
| GET /admin/product-types/:id | COVERED | `taxonomy.sql:603` (`shop.api_get_product_types_one`) | Returns type document. Strips _shop_description from metadata. |
| POST /admin/product-types/:id (update) | COVERED | `taxonomy.sql:608` (`shop.api_post_product_types_one`) | Accepts value, description, external_id. |
| DELETE /admin/product-types/:id | COVERED | `taxonomy.sql:613` (`shop.api_delete_product_types_one`) | Nullifies product type_id references. |

## Admin Product Options

| Capability | Status | File & Line | Notes |
|---|---|---|---|
| POST /admin/product-options (create) | COVERED | `options.sql:178` (`shop.api_optionbatch_create` -> `shop.catalog_option_create`) | Accepts title, values, is_exclusive, metadata, ranks. Validates ranks against values. |
| GET /admin/product-options (list) | COVERED | `p20_sql_reads.sql:49-64` (`shop.p20_api_admin_option_list`) | Returns {id, title, is_exclusive, values} per option. Supports q and is_exclusive query parameter filtering. |
| GET /admin/product-options/:id | COVERED | `p20_sql_reads.sql:70-95` (`shop.p20_api_admin_option_detail`) | Returns {id, title, is_exclusive, values, ranks}. Full document mode with rank information. |
| POST /admin/product-options/:id (update) | COVERED | `options.sql:493-496` (`shop.api_option_change` -> `shop.catalog_option_revise`) | Accepts is_exclusive, metadata, ranks. |
| DELETE /admin/product-options/:id | COVERED | `options.sql:498-501` (`shop.api_option_delete`) | Refuses when linked to products or variants (409). |
| GET /admin/product-options/:id/values | COVERED | `options.sql:88-94` (`shop.api_get_product_options_id_values`) | Returns values with count. |
| GET /admin/product-options/:id/values/:value | COVERED | `options.sql:96-104` (`shop.api_get_product_options_id_values_value`) | Returns single value. |
| POST /admin/product-options/:id/values/:value | COVERED | `options.sql:503-506` (`shop.api_option_value_change`) | Rename value, update metadata. |
| DELETE /admin/product-options/:id/values/:value | COVERED | `options.sql:508-511` (`shop.api_option_value_delete`) | Refuses when linked to variants (409). |
| POST /admin/products/:id/options/batch | COVERED | `options.sql:297-411` (`shop.api_optionbatch_products_id_options_batch`) | Add/remove/update options on a product. Supports ranks. |
| GET /admin/products/:id/options | COVERED | `options.sql:106-117` (`shop.api_get_products_id_options`) | Returns product-scoped options. |

## Admin Product Variants

| Capability | Status | File & Line | Notes |
|---|---|---|---|
| POST /admin/products/:id/variants (create) | COVERED | `variants.sql:621-639` (`shop.api_variants_create`) | Two modes: explicit ID with prices, or rich creation with managed inventory. |
| GET /admin/products/:id/variants (list) | COVERED | `variants.sql:230-233` (`shop.api_get_products_id_variants` -> `shop.catalog_variant_select`) | Supports q, order, limit, offset, fields, sku, manage_inventory. |
| GET /admin/products/:id/variants/:id | COVERED | `variants.sql:235-238` (`shop.api_get_products_id_variants_variant`) | Returns variant with field projection. |
| POST /admin/products/:id/variants/:id (update) | COVERED | `variants.sql:641-668` (`shop.api_post_products_id_variants_variant`) | Returns product document with variants. |
| DELETE /admin/products/:id/variants/:id | COVERED | `variants.sql:670-692` (`shop.api_delete_products_id_variants_variant`) | Refuses when cart/order lines reference variant (409). |
| POST /admin/products/:id/variants/batch | COVERED | `variants.sql:694-771` (`shop.api_variantbatch_post_products_id_variants_batch`) | Create/update/delete in one call. |
| GET /admin/product-variants (cross-product list) | COVERED | `variants.sql:240-243` (`shop.api_get_product_variants`) | Tenant-scoped, supports q, sku, fields. |
| Inventory link management | COVERED | `links.sql:247-260` (draw/settle/drop) | Variant-inventory-item links with required_quantity. |

## Store Collections

| Capability | Status | File & Line | Notes |
|---|---|---|---|
| GET /store/collections (list) | COVERED | `native/sql/65_taxonomy.sql:225-230` (`shop.collection_list` -> `shop.taxonomy_list`) | Tenant-scoped, external_id filter, pagination, field selection. |
| GET /store/collections/:id | COVERED | `native/sql/65_taxonomy.sql:232-237` (`shop.collection_get` -> `shop.taxonomy_get`) | Product expansion respects published status and sales channel. |
| Sales channel scoping | COVERED | `65_taxonomy.sql:76` (`shop.channel_allows`) | Products filtered by publishable key channel membership. |

## Store Product Categories

| Capability | Status | File & Line | Notes |
|---|---|---|---|
| GET /store/product-categories (list) | COVERED | `65_taxonomy.sql:211-216` (`shop.category_list` -> `shop.taxonomy_list`) | Only active, non-internal categories via `shop.visible_categories`. |
| GET /store/product-categories/:id | COVERED | `65_taxonomy.sql:218-223` (`shop.category_get` -> `shop.taxonomy_get`) | 404 for missing, inactive, or internal categories. |
| Hidden category filtering | COVERED | `65_taxonomy.sql:1-6` (`shop.visible_categories`) | `is_active AND NOT is_internal`. Children and parents filtered. |
| Product expansion | COVERED | `65_taxonomy.sql:52-77` (`shop.taxonomy_products`) | Published + channel-scoped products only. |

## Store Product Tags

| Capability | Status | File & Line | Notes |
|---|---|---|---|
| GET /store/product-tags (list) | COVERED | `65_taxonomy.sql:239-244` (`shop.tag_list` -> `shop.taxonomy_list`) | Supports q, external_id, fields, pagination. |
| GET /store/product-tags/:id | COVERED | `65_taxonomy.sql:246-251` (`shop.tag_get` -> `shop.taxonomy_get`) | Product expansion with published + channel filter. |

## Store Product Types

| Capability | Status | File & Line | Notes |
|---|---|---|---|
| GET /store/product-types (list) | COVERED | `65_taxonomy.sql:253-258` (`shop.type_list` -> `shop.taxonomy_list`) | Supports q, external_id, fields, pagination. |
| GET /store/product-types/:id | COVERED | `65_taxonomy.sql:260-265` (`shop.type_get` -> `shop.taxonomy_get`) | Product expansion with published + channel filter. |

## Store Product Variants

| Capability | Status | File & Line | Notes |
|---|---|---|---|
| GET /store/product-variants (list) | COVERED | `native/sql/62_variants.sql:147-150` (`shop.variant_list` -> `shop.variant_discovery`) | Tenant-scoped, published products, channel-filtered. |
| GET /store/product-variants/:id | COVERED | `native/sql/62_variants.sql:139-145` (`shop.variant_get` -> `shop.variant_discovery`) | 404 for missing or inaccessible variants. |
| Sales channel scoping | COVERED | `62_variants.sql:98-108` | Validates sales_channel_id[] against publishable key scope. |
| calculated_price with region | COVERED | `62_variants.sql:110-126` | Region-aware price calculation via `shop.pricing_unit`. |
| inventory_quantity | COVERED | `62_variants.sql:20-29` (`shop.variant_rows`) | Computes available stock from location levels. |
| GET /store/products/:id/variants | COVERED | `62_variants.sql:66-82` (`shop.variants`) | Product-scoped variant list. |

## Store Product Options

| Capability | Status | File & Line | Notes |
|---|---|---|---|
| GET /store/product-options (list) | COVERED | `p20_sql_reads.sql:136-151` (`shop.p20_api_store_option_list`) | Returns {id, title, is_exclusive, values}. Supports q and is_exclusive filtering. Published products only. |
| GET /store/product-options/:id | COVERED | `p20_sql_reads.sql:158-171` (`shop.p20_api_store_option_detail`) | Returns {id, title, is_exclusive, values}. Filters to published products via channel_allows. |
| is_exclusive filter | COVERED | `p20_sql_reads.sql:101-129` (`shop.p20_store_option_rows`) | Filters options by is_exclusive boolean parameter. |
| Free text search | COVERED | `p20_sql_reads.sql:101-129` (`shop.p20_store_option_rows`) | Supports q parameter for ILIKE title matching. |
| Locale translation | COVERED | `p20_sql_policy.sql:197-333` (`shop.p20_api_store_option_list_locale`, `shop.p20_api_store_option_detail_locale`) | Resolves translated titles and values from public.translation table when locale param provided. Falls back to originals. |

---

## Existing shop SQL Functions (p20-relevant)

### Taxonomy (native/admin/catalog/taxonomy.sql)
- `shop.admin_taxonomy_category_row`
- `shop.admin_taxonomy_category_ancestors`
- `shop.admin_taxonomy_category_branch`
- `shop.admin_taxonomy_category_page`
- `shop.admin_taxonomy_reindex`
- `shop.admin_taxonomy_category_write`
- `shop.admin_taxonomy_document`
- `shop.admin_taxonomy_detail`
- `shop.admin_taxonomy_page`
- `shop.admin_taxonomy_write`
- `shop.admin_taxonomy_remove`
- `shop.api_taxonomy_createcollection`
- `shop.api_get_collections`
- `shop.api_get_collections_one`
- `shop.api_post_collections_one`
- `shop.api_delete_collections_one`
- `shop.api_taxonomy_createcategory`
- `shop.api_get_product_categories`
- `shop.api_get_product_categories_one`
- `shop.api_post_product_categories_one`
- `shop.api_delete_product_categories_one`
- `shop.api_taxonomy_createtag`
- `shop.api_get_product_tags`
- `shop.api_get_product_tags_one`
- `shop.api_post_product_tags_one`
- `shop.api_delete_product_tags_one`
- `shop.api_taxonomy_createtype`
- `shop.api_get_product_types`
- `shop.api_get_product_types_one`
- `shop.api_post_product_types_one`
- `shop.api_delete_product_types_one`

### Options (native/admin/catalog/options.sql)
- `shop.catalog_option_defs`
- `shop.catalog_option_values`
- `shop.catalog_option_read`
- `shop.api_get_product_options`
- `shop.api_get_product_options_id`
- `shop.api_get_product_options_id_values`
- `shop.api_get_product_options_id_values_value`
- `shop.api_get_products_id_options`
- `shop.catalog_option_choice`
- `shop.catalog_option_validate_ranks`
- `shop.catalog_option_create`
- `shop.api_optionbatch_create`
- `shop.catalog_product_option_ranks`
- `shop.api_optionbatch_products_id_options_batch`
- `shop.catalog_option_revise`
- `shop.api_option_change`
- `shop.api_option_delete`
- `shop.api_option_value_change`
- `shop.api_option_value_delete`
- `shop.catalog_set_option_ids`

### Variants (native/admin/catalog/variants.sql)
- `shop.catalog_variant_key`
- `shop.catalog_variant_parent`
- `shop.catalog_variant_document`
- `shop.catalog_variant_fields`
- `shop.catalog_variant_check_query`
- `shop.catalog_variant_projection`
- `shop.catalog_variant_select`
- `shop.api_get_products_id_variants`
- `shop.api_get_products_id_variants_variant`
- `shop.api_get_product_variants`
- `shop.catalog_variant_validate`
- `shop.catalog_variant_prices`
- `shop.catalog_variant_inventory`
- `shop.catalog_set_variant_choices`
- `shop.catalog_variant_write`
- `shop.catalog_variant_delete`
- `shop.catalog_create_priced_variant`
- `shop.api_variants_create`
- `shop.api_post_products_id_variants_variant`
- `shop.api_delete_products_id_variants_variant`
- `shop.api_variantbatch_post_products_id_variants_batch`

### Store Taxonomy (native/sql/65_taxonomy.sql)
- `shop.visible_categories`
- `shop.taxonomy_rows`
- `shop.taxonomy_products`
- `shop.taxonomy_fields`
- `shop.taxonomy_document`
- `shop.taxonomy_get`
- `shop.taxonomy_list`
- `shop.category_list`
- `shop.category_get`
- `shop.collection_list`
- `shop.collection_get`
- `shop.tag_list`
- `shop.tag_get`
- `shop.type_list`
- `shop.type_get`

### Store Variants (native/sql/62_variants.sql)
- `shop.variant_available`
- `shop.variant_rows`
- `shop.browse_products`
- `shop.variants`
- `shop.variant_discovery`
- `shop.variant_get`
- `shop.variant_list`

### Store Options (native/sql/69_support.sql)
- `shop.option_rows`
- `shop.option_list`
- `shop.option_get`

### P20 SQL Reads (native/admin/p20_catalog/p20_sql_reads.sql)
- `shop.p20_admin_option_rows`
- `shop.p20_api_admin_option_list`
- `shop.p20_api_admin_option_detail`
- `shop.p20_store_option_rows`
- `shop.p20_api_store_option_list`
- `shop.p20_api_store_option_detail`

### P20 SQL Policy (native/admin/p20_catalog/p20_sql_policy.sql)
- `shop.p20_option_translation`
- `shop.p20_store_option_with_locale`
- `shop.p20_api_store_option_list_locale`
- `shop.p20_api_store_option_detail_locale`
- `shop.p20_collection_validate_products`
- `shop.p20_category_validate_products`

---

## Gaps vs Medusa (resolved)

All five gaps identified in the original audit have been addressed by this lane:

1. **Admin product-options list missing `title` and `is_exclusive` fields, and missing `q`/`is_exclusive` filtering** -- RESOLVED by `shop.p20_api_admin_option_list` (p20_sql_reads.sql:49-64). Returns full {id, title, is_exclusive, values} with q and is_exclusive parameter support. Requires wiring patch in native/sql/91_admin.sql (routes 516-517).

2. **Admin product-options detail missing `title` and `is_exclusive` fields** -- RESOLVED by `shop.p20_api_admin_option_detail` (p20_sql_reads.sql:70-95). Returns {id, title, is_exclusive, values, ranks}. Requires same wiring patch as gap 1.

3. **Store product-options missing `title` field and `is_exclusive`/`q` filtering** -- RESOLVED by `shop.p20_api_store_option_list` and `shop.p20_api_store_option_detail` (p20_sql_reads.sql:136-171). Filters to published products via channel_allows. Requires wiring patch in native/sql/90_request.sql.

4. **Product option translation support (locale)** -- RESOLVED by `shop.p20_api_store_option_list_locale` and `shop.p20_api_store_option_detail_locale` (p20_sql_policy.sql:197-333). Reads translations from public.translation table for resource_type 'product_option' and 'product_option_value'. Falls back to original values when no translation exists. Requires wiring patch in native/sql/90_request.sql.

5. **Store product-options `is_exclusive` field in response** -- RESOLVED as part of gap 3. All store option responses now include is_exclusive from product_option.is_exclusive.

### Additional policy functions implemented

- `shop.p20_collection_validate_products` - Validates tenant isolation for collection-product batch link operations
- `shop.p20_category_validate_products` - Validates tenant isolation for category-product batch link operations
- `shop.p20_option_translation` - Low-level translation lookup from public.translation table
- `shop.p20_store_option_with_locale` - Resolves single option document with translated title and values
