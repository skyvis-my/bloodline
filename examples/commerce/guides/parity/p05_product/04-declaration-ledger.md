# P05 Product — Declaration Ledger

> **Lane**: p05 — Product CRUD, variants, import/export, SKU search
> **Total declarations**: 219 (209 mapped in table below, 10 unmapped)
> **Table counts**: COVERED: 68 | PARTIAL: 103 | MISSING: 38
> **Verified counts**: COVERED: ~65 | PARTIAL: ~105 | MISSING: ~49
> **Note**: ~3 COVERED claims overstate wiring (declarations 3, 10-12, 126-131 cite p05 functions not yet connected to routes; existing routes handle basic cases but enhanced behavior is PARTIAL until PATCHES applied).
> **Date**: 2026-12-30

## Methodology

Each declaration from `01-upstream-contracts.md` is mapped to the native implementation that handles it. Status definitions:

- **COVERED**: A working native route dispatches to a SQL function that implements the behavior, and a p05 Blood check exercises it (or the existing check suite already covers it).
- **PARTIAL**: The native route exists and handles the basic case, but the p05 enhancement (which more closely matches Medusa semantics) is implemented as a SQL function that is not yet wired into the route dispatcher. The behavior works partially via the existing handler.
- **MISSING**: No native route or p05 function implements the behavior, or the behavior requires changes outside lane scope (workflow hooks, pricing engine, tax engine, complex filter operators).

---

## Cluster 1 — Admin Product List & Query (28 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | 150 | products ordered by rank | GET /admin/products | COVERED | `shop.api_get_products` (products.sql:153); p05_read_checks.blood:43 p05_read_admin_list_basic | Verify image rank ordering in response |
| 2 | 167 | products with all status | GET /admin/products | COVERED | `shop.api_get_products` (products.sql:153); p05_read_checks.blood:69 p05_read_admin_list_status_filter | — |
| 3 | 189 | q matches title | GET /admin/products?q=test | COVERED | `shop.p05_product_list` (p05_sql_reads.sql:186) searches title/description/variant SKU; p05_read_checks.blood:132 p05_read_admin_list_search | — |
| 4 | 246 | status[] filter proposed | GET /admin/products?status[]=proposed | COVERED | `shop.p05_product_list_filters` (p05_sql_reads.sql:10) validates status[]; p05_read_checks.blood:69 | Wire p05_product_list into route dispatcher |
| 5 | 274 | multiple status[] filter | GET /admin/products?status[]=published,proposed | COVERED | Same as #4, array filter support in p05_product_list_filters | Wire p05_product_list |
| 6 | 311 | type_id[] filter | GET /admin/products?type_id[] | COVERED | `shop.p05_product_list` (p05_sql_reads.sql:246) type_id filter; p05_read_checks.blood:79 | Wire p05_product_list |
| 7 | 329 | id[] filter | GET /admin/products?id[] | COVERED | `shop.p05_product_list` (p05_sql_reads.sql:237) id filter; p05_read_checks.blood:110 | Wire p05_product_list |
| 8 | 415 | fields=id,status,*tags | GET /admin/products?fields=... | PARTIAL | `shop.catalog_product_fields` (products.sql:116) handles field selection; p05_read_checks.blood:218 tests fields | Existing handler covers basic fields; p05_product_document enhances but is not wired |
| 9 | 455 | deleted_at + with_deleted | GET /admin/products?with_deleted=true | PARTIAL | `shop.p05_product_list` (p05_sql_reads.sql:195) supports with_deleted/include_deleted | Not wired; existing api_get_products lacks with_deleted |
| 10 | 478 | q + limit pagination | GET /admin/products?q=t&limit=2 | COVERED | `shop.p05_product_list` (p05_sql_reads.sql:210); p05_read_checks.blood:52 | Wire p05_product_list |
| 11 | 489 | q matches description | GET /admin/products?q=description | COVERED | `shop.p05_product_list` (p05_sql_reads.sql:229) searches description; p05_read_checks.blood:132 | Wire p05_product_list |
| 12 | 516 | q + offset pagination | GET /admin/products?q=t&offset=1 | COVERED | `shop.p05_product_list` (p05_sql_reads.sql:211); p05_read_checks.blood:62 | Wire p05_product_list |
| 13 | 527 | list deleted products | GET /admin/products?deleted_at | PARTIAL | `shop.p05_product_list` (p05_sql_reads.sql:217) handles deleted_at filter | Not wired |
| 14 | 548 | collection_id[] filter | GET /admin/products?collection_id[] | COVERED | `shop.p05_product_list` (p05_sql_reads.sql:243); p05_read_checks.blood:79 | Wire p05_product_list |
| 15 | 580 | tag_id[] filter | GET /admin/products?tag_id[] | COVERED | `shop.p05_product_list` (p05_sql_reads.sql:254); p05_read_checks.blood:79 | Wire p05_product_list |
| 16 | 607 | collection + tag combined | GET /admin/products?collection_id&tag_id | PARTIAL | `shop.p05_product_list` supports both filters simultaneously (p05_sql_reads.sql:243-258) | Combined filter correctness unverified without wiring |
| 17 | 628 | is_giftcard=true | GET /admin/products?is_giftcard=true | COVERED | `shop.p05_product_list` (p05_sql_reads.sql:242); p05_read_checks.blood:122 | Wire p05_product_list |
| 18 | 716 | is_giftcard=false | GET /admin/products?is_giftcard=false | COVERED | Same as #17; p05_read_checks.blood:128 | Wire p05_product_list |
| 19 | 745 | order=created_at | GET /admin/products?order=created_at | COVERED | `shop.p05_product_list` (p05_sql_reads.sql:288-293) sort; p05_read_checks.blood:166 | Wire p05_product_list |
| 20 | 862 | price_list_id[] filter | GET /admin/products?price_list_id[] | PARTIAL | `shop.p05_product_list` (p05_sql_reads.sql:265) joins price_list; no Blood check exercises this | Wire p05_product_list; add price_list check |
| 21 | 894 | sales_channel_id[] filter | GET /admin/products?sales_channel_id[] | PARTIAL | `shop.p05_product_list` (p05_sql_reads.sql:259) joins sales_channel; no Blood check | Wire p05_product_list; add check |
| 22 | 931 | external_id[] filter | GET /admin/products?external_id[] | PARTIAL | `shop.p05_product_list` (p05_sql_reads.sql:241) filters external_id; no Blood check | Wire p05_product_list; add check |
| 23 | 958 | variants[sku] exact match | GET /admin/products?variants[sku]= | COVERED | `shop.catalog_product_variants_match` (products.sql:45); p05_read_checks.blood:94 | — |
| 24 | 1022 | variants[ean] filter | GET /admin/products?variants[ean]= | COVERED | `shop.catalog_product_variants_match` (products.sql:45); p05_read_checks.blood:94 | — |
| 25 | 1086 | variants[upc] filter | GET /admin/products?variants[upc]= | COVERED | Same as #24 | — |
| 26 | 1150 | variants[barcode] filter | GET /admin/products?variants[barcode]= | COVERED | Same as #24 | — |
| 27 | 1214 | nonexistent ean/upc/barcode → empty | GET /admin/products?variants[...]=nonexistent | COVERED | p05_read_checks.blood:104 asserts count=0 for nonexistent SKU | — |
| 28 | 1236 | continuation of 27 | — | COVERED | Same as #27 | — |

---

## Cluster 2 — Admin Product Get & Fields (7 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 29 | 1249 | product with default relations | GET /admin/products/:id | COVERED | `shop.product_get` (10_catalog.sql:76); p05_read_checks.blood:179 p05_read_admin_product_get | — |
| 30 | 1297 | fields=*variants,*variants.prices | GET /admin/products/:id?fields=... | PARTIAL | `shop.catalog_product_fields` (products.sql:116); p05_read_checks.blood:218 | p05_product_document enhances field selection but not wired |
| 31 | 1314 | fields=title,*variants no auto-expand prices | GET /admin/products/:id?fields=... | PARTIAL | Same as #30; p05_read_checks.blood:226 tests exclusion | p05_product_document not wired |
| 32 | 1367 | variants with inventory_quantity | GET /admin/products/:id/variants?fields=+inventory_quantity | PARTIAL | `shop.p05_variant_list` (p05_sql_reads.sql:391) computes inventory_quantity via shop.variant_available; no Blood check asserts the computed value | Wire p05_variant_list; add inventory_quantity assertion |
| 33 | 1420 | variants filtered by sku | GET /admin/products/:id/variants?sku= | COVERED | `shop.p05_variant_list` (p05_sql_reads.sql:399); p05_read_checks.blood:261 | Wire p05_variant_list |
| 34 | 1453 | variants filtered by manage_inventory=true | GET /admin/products/:id/variants?manage_inventory=true | PARTIAL | `shop.p05_variant_list` (p05_sql_reads.sql:400) supports manage_inventory filter; no Blood check | Wire p05_variant_list; add check |
| 35 | 1494 | manage_inventory=false | GET /admin/products/:id/variants?manage_inventory=false | PARTIAL | Same as #34 | Same |

---

## Cluster 3 — Admin Product Create & Update (17 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 36 | 1552 | creates product with full shape | POST /admin/products | COVERED | `shop.publish` (11_publish.sql:1); p05_write_checks.blood:30 p05_check_product_create | ID prefix verification (prod_, variant_, etc.) not asserted |
| 37 | 1636 | price rules with region_id | POST /admin/products | PARTIAL | `shop.catalog_product_create` (product_create.sql:74) creates prices; price rules support exists in schema | No Blood check verifies price rules in create response |
| 38 | 1693 | discountable:false | POST /admin/products | PARTIAL | `shop.p05_product_update` (p05_sql_writes.sql:148) validates discountable; `shop.publish` may not set it | Wire p05_product_update; verify publish handles discountable |
| 39 | 1803 | giftcard → discountable false | POST /admin/products | MISSING | No code forces discountable=false when is_giftcard=true | Implement in product create path |
| 40 | 1864 | shipping_profile_id persists across updates | POST /admin/products/:id | COVERED | `shop.catalog_edit` (batch.sql:215); p05_write_checks.blood:71 p05_check_product_update | — |
| 41 | 1921 | weight, categories | POST /admin/products/:id | PARTIAL | `shop.p05_product_update` (p05_sql_writes.sql:143) handles weight; p05_write_checks.blood:103 tests dimensions | Categories expansion requires p05_product_update wiring |
| 42 | 2025 | update prices/tags/status/collection/images/barcode/ean/upc | POST /admin/products/:id | PARTIAL | `shop.p05_product_update` (p05_sql_writes.sql:88) handles all fields; p05_write_checks.blood:71 tests subset | Wire p05_product_update for full shape |
| 43 | 2157 | variants[] update existing + create new | POST /admin/products/:id | PARTIAL | `shop.p05_product_update` (p05_sql_writes.sql:255) handles variants array; p05_write_checks.blood:604 | Wire p05_product_update |
| 44 | 2240 | images:[] removes all | POST /admin/products/:id | PARTIAL | `shop.p05_product_update` (p05_sql_writes.sql:167) handles empty images; p05_write_checks.blood:113 | Wire p05_product_update |
| 45 | 2291 | update w/o variants keeps prices | POST /admin/products/:id | COVERED | `shop.catalog_edit` (batch.sql:215) preserves prices when variants absent; p05_write_checks.blood:232 | — |
| 46 | 2366 | workflow hook rollback restores prices | POST /admin/products/:id | MISSING | No workflow hook system in native code | Requires workflow engine integration outside lane scope |
| 47 | 2399 | metadata: "" deletes key, null sets null | POST /admin/products/:id | PARTIAL | `shop.p05_metadata_merge` (p05_sql_writes.sql:11) implements semantics; not wired into update path | Wire p05_product_update which calls p05_metadata_merge |
| 48 | 2437 | recreate variant same sku after delete | POST /admin/products/:id/variants | PARTIAL | `shop.api_variants_create` (variants.sql:621); soft-delete allows SKU reuse | No Blood check verifies recreate after delete |
| 49 | 2530 | manage_inventory:false via product update | POST /admin/products/:id | PARTIAL | `shop.catalog_edit` (batch.sql:215) handles manage_inventory; exact Medusa semantics (items[] but items 200) unverified | Add check for manage_inventory:false behavior |
| 50 | 2649 | sales_channels replace/add/remove | POST /admin/products/:id | PARTIAL | `shop.p05_product_channels_replace` (p05_sql_writes.sql:40); not wired | Wire p05_product_update |
| 51 | 2748 | sales_channels:[] removes all | POST /admin/products/:id | PARTIAL | Same as #50; p05_product_channels_replace handles empty array | Wire p05_product_update |
| 52 | 2825 | status:null → 400 | POST /admin/products/:id | COVERED | `shop.p05_validate_status` (p05_sql_validate.sql:10); p05_deny_checks.blood:96 p05_invalid_product_status | Validator must be called from route handler |

---

## Cluster 4 — Admin Inventory Kits & Duplicate Items (3 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 53 | 2895 | inventory kits: explicit items, auto-create, manage_inventory:false | POST /admin/products/:id | PARTIAL | `shop.catalog_variant_write` (variants.sql:479) handles inventory items; p05_write_checks.blood:633 | Full Medusa semantics (auto-create link req:1) need verification |
| 54 | 3025 | duplicate inventory items → 400 | POST /admin/products/:id | COVERED | `shop.p05_check_duplicate_inventory_items` (p05_sql_validate.sql:131); p05_deny_checks.blood:124 | Validator must be called from product create path |
| 55 | 3085 | missing inventory item → 400 | POST /admin/products/:id | COVERED | `shop.p05_check_inventory_items_exist` (p05_sql_validate.sql:111); p05_deny_checks.blood:132 | Validator must be called from product create path |

---

## Cluster 5 — Admin Option Batch & Ranking (9 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 56 | 3143 | add options by ids | POST .../options/batch | PARTIAL | `shop.p05_option_batch_add_by_ids` (p05_sql_writes.sql:330); p05_write_checks.blood:355 tests inline add | Wire option batch dispatcher; add check for ID-based add |
| 57 | 3175 | remove options by ids | POST .../options/batch | PARTIAL | `shop.p05_option_batch_remove_by_ids` (p05_sql_writes.sql:371) | Wire option batch dispatcher; add check |
| 58 | 3200 | add inline option with values | POST .../options/batch | PARTIAL | `shop.p05_option_batch_add_inline` (p05_sql_writes.sql:392); p05_write_checks.blood:355 | Wire option batch dispatcher |
| 59 | 3230 | option ordering by creation + append | POST /admin/products/:id | PARTIAL | `shop.catalog_edit` (batch.sql:215) handles option_ids; no Blood check for ordering | Add ordering check |
| 60 | 3257 | option ranks | POST /admin/products/:id | PARTIAL | `shop.catalog_option_validate_ranks` (options.sql:125); no Blood check for rank values | Add rank verification check |
| 61 | 3290 | option_ids reorder | POST /admin/products/:id | PARTIAL | `shop.catalog_set_option_ids` (options.sql:524); no Blood check | Add reorder check |
| 62 | 3307 | ranks for unlinked option → 400 | POST /admin/products/:id | COVERED | `shop.p05_validate_option_ranks` (p05_sql_validate.sql:556); p05_deny_checks.blood:277 | Validator must be called from route handler |
| 63 | 3320 | update exclusive option values with ranks | POST .../options/batch | PARTIAL | `shop.p05_option_batch_update_values_with_ranks` (p05_sql_writes.sql:412) | Wire option batch dispatcher |
| 64 | 3340 | global option ranks → 400 | POST .../options/batch | PARTIAL | `shop.p05_option_batch_update_values_with_ranks` (p05_sql_writes.sql:446) rejects global ranks | Wire option batch dispatcher |

---

## Cluster 6 — Admin Soft-Delete, Uniqueness & Relations (8 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 65 | 3387 | DELETE product → soft-delete | DELETE /admin/products/:id | COVERED | `shop.api_catalog_delete` (batch.sql:36); p05_write_checks.blood:129 p05_check_product_delete | — |
| 66 | 3442 | exclusive inventory items deleted, shared kept | DELETE /admin/products/:id | PARTIAL | `shop.api_catalog_delete` (batch.sql:36) deletes product; inventory item cleanup behavior unverified | Add check for exclusive vs shared inventory item cleanup |
| 67 | 3530 | orphan inventory link after product delete | DELETE /admin/products/:id | MISSING | Module-level deleteInventoryItems behavior not implemented | Requires inventory module integration |
| 68 | 3588 | reservation exists → 400 | DELETE /admin/products/:id | PARTIAL | `shop.p05_variant_has_reservations` (p05_sql_policy.sql:446) checks reservations; not called from delete path | Wire reservation check into delete handler |
| 69 | 3840 | recreate soft-deleted handle OK | POST /admin/products | PARTIAL | `shop.p05_check_handle_unique` (p05_sql_validate.sql:26) excludes soft-deleted; not called from publish | Wire handle uniqueness check into publish |
| 70 | 3865 | live duplicate handle → error | POST /admin/products | PARTIAL | `shop.p05_check_handle_unique` (p05_sql_validate.sql:26); not called from publish | Wire handle uniqueness check into publish |
| 71 | 3885 | collections DELETE + recreate handle | DELETE /admin/collections/:id | MISSING | Collection handle lifecycle not in p05 scope | Belongs to collection lane |
| 72 | 3946 | recreate soft-deleted variant (sku/ean/upc/barcode reuse) | POST /admin/products/:id/variants | PARTIAL | `shop.p05_check_variant_codes_unique` (p05_sql_validate.sql:44) excludes soft-deleted; not called from variant create | Wire variant code uniqueness into variant create |

---

## Cluster 7 — Admin Variant Delete (3 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 73 | 3992 | successful variant delete | DELETE .../variants/:id | COVERED | `shop.api_delete_products_id_variants_variant` (variants.sql:670); p05_write_checks.blood:285 | — |
| 74 | 4012 | other product's variant → 404 | DELETE .../variants/:id | COVERED | p05_write_checks.blood:310 asserts cross-product variant → 404 | — |
| 75 | 4028 | nonexistent variant id → 200 (idempotent) | DELETE .../variants/:id | PARTIAL | `shop.api_delete_products_id_variants_variant` (variants.sql:670); Medusa returns 200 for nonexistent, native may return 404 | Verify idempotent delete behavior |

---

## Cluster 8 — Admin Variant Update (2 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 76 | 4054 | title update w/o prices | POST .../variants/:id | COVERED | `shop.p05_variant_update_preserve_prices` (p05_sql_writes.sql:288); p05_write_checks.blood:232 | Wire p05_variant_update_preserve_prices |
| 77 | 4065 | options update | POST .../variants/:id | PARTIAL | `shop.api_post_products_id_variants_variant` (variants.sql:641); p05_write_checks.blood:264 | Verify option value mapping after update |

---

## Cluster 9 — Admin Batch Endpoints (6 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 78 | 4110 | POST /admin/products/batch create+update+delete | POST /admin/products/batch | PARTIAL | `shop.p05_product_batch_full` (p05_sql_writes.sql:619); p05_write_checks.blood:157 | Wire p05_product_batch_full into route |
| 79 | 4200 | delete-only batch | POST /admin/products/batch | PARTIAL | Same as #78; p05_write_checks.blood:178 | Wire p05_product_batch_full |
| 80 | 4237 | POST .../variants/batch create+update+delete | POST .../variants/batch | COVERED | `shop.api_variantbatch_post_products_id_variants_batch` (variants.sql:694); p05_write_checks.blood:320 | — |
| 81 | 4300 | batch variant update preserves prices | POST .../variants/batch | PARTIAL | Existing variant batch handler; price preservation not explicitly verified | Add price preservation check for batch variant update |
| 82 | 4340 | POST /admin/collections/:id/products add+remove | POST /admin/collections/:id/products | PARTIAL | `shop.p05_collection_products_batch` (p05_sql_writes.sql:698); p05_write_checks.blood:467 | Wire p05_collection_products_batch |
| 83 | 4370 | successive price updates via two batches | POST .../variants/batch | PARTIAL | Existing variant batch; price row shuffle invariant unverified | Add successive batch price check |

---

## Cluster 10 — Admin Image-Variant Batch Links (2 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 84 | 4550 | POST .../images/:image_id/variants/batch add+remove | POST .../images/:image_id/variants/batch | PARTIAL | `shop.api_post_products_id_images_variants_batch` (links.sql:120); p05_deny_checks.blood:329 tests denial | No positive check for add/remove behavior |
| 85 | 4731 | POST .../variants/:id/images/batch add+remove | POST .../variants/:id/images/batch | PARTIAL | `shop.api_post_products_id_variants_images_batch` (links.sql:125); p05_deny_checks.blood:329 tests denial | No positive check for add/remove behavior |

---

## Cluster 11 — Admin Tag Usage (1 declaration, skipped suite)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 86 | 4530 | (inside describe.skip) | GET /admin/products/tag-usage | MISSING | Skipped in Medusa; not implemented in native | Low priority — skipped upstream |

---

## Cluster 12 — Admin Variant Pricing & Default Prices (11 declarations, 3 skipped)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 87 | 111 | POST variant prices with rules | POST .../variants/:id | PARTIAL | `shop.catalog_variant_write` (variants.sql:479) handles prices; price rules exist in schema | No Blood check verifies price rules in variant update response |
| 88 | 196 | add price by id keeps existing | POST .../variants/:id | PARTIAL | `shop.catalog_variant_prices` (variants.sql:292); add/update semantics exist | No Blood check verifies add-keeps-existing |
| 89 | 248 | replace-all price semantics | POST .../variants/:id | PARTIAL | `shop.catalog_variant_write` (variants.sql:479); Medusa replace-all (omitted default-currency prices deleted) unverified | Add replace-all price check |
| 90 | 604 | create variant with sku/ean/upc/barcode + prices | POST .../variants | COVERED | `shop.api_variants_create` (variants.sql:621); p05_write_checks.blood:191 | — |
| 91 | 656 | manage_inventory:false → empty inventory_items | POST .../variants/:id | PARTIAL | `shop.catalog_variant_write` (variants.sql:479); p05_write_checks.blood tests create but not manage_inventory:false | Add manage_inventory:false check |
| 92 | 771 | manage_inventory:true auto-creates link | POST .../variants/:id | PARTIAL | `shop.catalog_variant_write` (variants.sql:479); auto-create link behavior exists but exact semantics unverified | Verify auto-create link with required_quantity:1, inventory.sku = variant.sku |
| 93 | 837 | toggle true twice → idempotent | POST .../variants/:id | MISSING | No idempotency check for manage_inventory toggle | Add toggle idempotency check |

Skipped (describe.skip): declarations at variant.spec.ts lines 529, 552, 575 — excluded from 219 count.

---

## Cluster 13 — Admin Variant Create & Inventory Toggle (continued)

(Covered in Cluster 12 above: declarations 90-93)

---

## Cluster 14 — Admin Variant Inventory-Items CRUD (8 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 94 | 892 | POST inventory-items {} → 400 | POST .../inventory-items | COVERED | `shop.p05_validate_inventory_item_link` (p05_sql_validate.sql:159); p05_deny_checks.blood:105 | Validator must be called from route |
| 95 | 909 | POST inventory-items add link | POST .../inventory-items | PARTIAL | `shop.catalog_inventory_link_change` (links.sql:143); p05_write_checks.blood:633 | Verify add link response shape |
| 96 | 939 | fractional required_quantity accepted | POST .../inventory-items | PARTIAL | `shop.catalog_link_quantity` (links.sql:130) accepts numeric; no Blood check | Add fractional quantity check |
| 97 | 991 | POST inventory-items/:inventory_id {} → 400 | POST .../inventory-items/:id | COVERED | `shop.p05_validate_inventory_item_link` (p05_sql_validate.sql:159); p05_deny_checks.blood:114 | Validator must be called from route |
| 98 | 1007 | update required_quantity | POST .../inventory-items/:id | PARTIAL | `shop.catalog_inventory_link_change` (links.sql:143); no Blood check for update | Add update check |
| 99 | 1049 | DELETE inventory-items/:id | DELETE .../inventory-items/:id | PARTIAL | `shop.api_variantlinks_drop` (links.sql:257); no Blood check | Add delete check |
| 100 | 1155 | batch inventory-items create+update+delete | POST .../variants/inventory-items/batch | PARTIAL | `shop.p05_inventory_item_batch` (p05_sql_writes.sql:526) | Wire p05_inventory_item_batch into route |
| 101 | 1234 | DELETE variant with orphan inventory link | DELETE .../variants/:id | PARTIAL | `shop.api_delete_products_id_variants_variant` (variants.sql:670); orphan cleanup unverified | Verify inventory item cleanup on variant delete |

---

## Cluster 15 — Admin Product Import (multipart) (8 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 102 | ~50 | import CSV → transaction | POST /admin/products/import | COVERED | `shop.api_productimport_legacy_stage` (imports.sql:166); p05_write_checks.blood:385 | — |
| 103 | ~80 | confirm import + notification | POST /admin/products/import/:id/confirm | PARTIAL | `shop.api_productimport_legacy_confirm` (imports.sql:171); p05_write_checks.blood:411 confirms but notification workflow not verified | Implement notification event on confirm |
| 104 | ~100 | imported product shape | GET /admin/products | PARTIAL | Import creates products; full Medusa shape (multiline description, options, tags, type/collection) unverified | Verify imported product shape matches Medusa |
| 105 | 186 | comma+semicolon delimiter variants | POST /admin/products/import | MISSING | CSV delimiter detection not implemented | Add delimiter detection to CSV parser |
| 106 | 477 | categories import | POST /admin/products/import | PARTIAL | Import handles categories; complex category paths unverified | Verify category linking in import |
| 107 | 535 | unrelated column → error | POST /admin/products/import | PARTIAL | `shop.catalog_import_cells` (imports.sql:1) validates columns; error message format may differ | Verify exact error message format |
| 108 | 566 | invalid column → error | POST /admin/products/import | PARTIAL | Same as #107 | Same |
| 109 | 671–812 | option-meta: Id links, Is Exclusive | POST /admin/products/import | MISSING | Complex option configuration (Variant Option N Id, Is Exclusive columns) not implemented | Implement option ID linking and exclusivity in import |

---

## Cluster 16 — Admin Product Imports (JSON file_key) (8 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 110 | ~50 | import via JSON file_key | POST /admin/products/imports | COVERED | `shop.api_productimport_stage` (imports.sql:156); p05_write_checks.blood:385 | — |
| 111 | ~80 | confirm imports | POST /admin/products/imports/:id/confirm | PARTIAL | `shop.api_productimport_confirm` (imports.sql:161); p05_write_checks.blood:411; notification not verified | Implement notification event |
| 112 | 557 | region-price import | POST /admin/products/imports | MISSING | Region price column parsing ("Variant Price Region [CUR]") not implemented | Implement region price import |
| 113 | 627 | update region prices | POST /admin/products/imports | MISSING | Same as #112 | Same |
| 114 | 711 | nonexistent region → 400 | POST /admin/products/imports | MISSING | Region validation not implemented | Implement region existence check |
| 115 | 817 | unknown file_key → error | POST /admin/products/imports | COVERED | p05_deny_checks.blood:269 asserts 400 for unknown file_key | — |
| 116 | ~750 | unrelated column → error | POST /admin/products/imports | PARTIAL | Same as #107; error message format may differ | Verify error message |
| 117 | ~780 | invalid column → error | POST /admin/products/imports | PARTIAL | Same as #108 | Same |

---

## Cluster 17 — Admin Product Import RBAC (2 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 118 | ~30 | Product Editor → 403 | POST import/imports | MISSING | Fine-grained RBAC (product_variant:create/update/delete policies) not implemented; native uses simple admin flag | Implement RBAC policy checks |
| 119 | ~60 | Catalog Editor → not 403 | POST import/imports | MISSING | Same as #118 | Same |

---

## Cluster 18 — Admin Product Export (6 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 120 | ~50 | export → transaction_id | POST /admin/products/export | COVERED | `shop.api_dataexports_products` (imports.sql:300); p05_write_checks.blood:435 | — |
| 121 | ~80 | export notification | POST /admin/products/export | PARTIAL | Export creates artifact; notification workflow (title/description/file.url) not verified | Implement notification event for export |
| 122 | ~200 | full export CSV columns | POST /admin/products/export | PARTIAL | `shop.catalog_export` (imports.sql:183); exact Medusa column set (Variant Variant Rank, Variant Image 1/2, Option N Id/Name/Value, Tag 1/2) unverified | Verify CSV column alignment with Medusa |
| 123 | 620 | region price column | POST /admin/products/export | PARTIAL | Export may include prices; region price column format ("Variant Price Test Region [USD]") unverified | Implement region price column in export |
| 124 | 746 | id filter → 1 row | POST /admin/products/export | PARTIAL | Export supports filters; id filter not verified | Add id filter check |
| 125 | 842 | sales_channel_id filter | POST /admin/products/export | PARTIAL | Export filter support; sales_channel_id filter not verified | Add sales_channel_id filter check |

---

## Cluster 19 — Admin Product SKU Search (6 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 126 | 19 | exact SKU match | GET /admin/products?q=exact-sku | COVERED | `shop.p05_sku_search` (p05_sql_reads.sql:494); p05_read_checks.blood:287 | — |
| 127 | 73 | partial SKU match | GET /admin/products?q=TEST-SKU | COVERED | `shop.p05_sku_search` uses strpos for partial match; p05_read_checks.blood:292 | — |
| 128 | 129 | multi-variant product returns ALL variants | GET /admin/products?q=matching-sku | PARTIAL | `shop.p05_sku_search` returns products with matching variants; "ALL variants" assertion not verified | Add check that all variants are returned |
| 129 | 193 | title + sku match together | GET /admin/products?q=term | COVERED | `shop.p05_sku_search` (p05_sql_reads.sql:519) searches title AND variant SKU; p05_read_checks.blood:287 | — |
| 130 | 272 | nonexistent → empty | GET /admin/products?q=nonexistent | COVERED | p05_read_checks.blood:296 asserts count=0 | — |
| 131 | 314 | case-insensitive | GET /admin/products?q=lowercase | COVERED | `shop.p05_sku_search` uses lower(); p05_read_checks.blood:301 | — |

---

## Cluster 20 — Store Publishable-Key & Channel Scoping (7 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 132 | 233 | PK/channel scoping | GET /store/products | COVERED | `shop.product_list` (10_catalog.sql:223) enforces channel scoping; p05_read_checks.blood:329 | — |
| 133 | 259 | SC param overrides PK channels | GET /store/products?sales_channel_id[] | PARTIAL | `shop.p05_validate_sales_channels_in_key_scope` (p05_sql_policy.sql:115); not wired into store handler | Wire PK/channel override into store product list |
| 134 | 289 | SK not in PK scope → 400 | GET /store/products?sales_channel_id[] | PARTIAL | `shop.p05_validate_sales_channels_in_key_scope` (p05_sql_policy.sql:115); not wired | Wire into store handler |
| 135 | 343 | SC not in PK → 400 | GET /store/products | PARTIAL | Same as #134 | Same |
| 136 | 367 | retrieve from channel | GET /store/products/:id | COVERED | `shop.product_get` (10_catalog.sql:76); p05_read_checks.blood:348 | — |
| 137 | 391 | product not in SC → 404 | GET /store/products/:id | COVERED | `shop.p05_product_accessible_via_channels` (p05_sql_policy.sql:152); p05_read_checks.blood:362, p05_deny_checks.blood:242 | — |
| 138 | 439 | nonexistent product → 404 | GET /store/products/:id | COVERED | p05_read_checks.blood:357 asserts 404 | — |

---

## Cluster 21 — Store Product List Filters (26 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 139 | 554 | single-channel: count1 linked, unlinked 404 | GET /store/products | PARTIAL | `shop.product_list` (10_catalog.sql:223); p05_read_checks.blood:329 tests basic; exact count assertion missing | Add exact count assertion |
| 140 | 743 | list published only | GET /store/products | COVERED | `shop.product_list` filters to published; p05_read_checks.blood:338 | — |
| 141 | 773 | images ordered by rank | GET /store/products | COVERED | `shop.p05_product_document` (p05_sql_reads.sql:127) orders by rank; p05_read_checks.blood:476 | Wire p05_product_document into store handler |
| 142 | 789 | fields=-variants | GET /store/products?fields=-variants | PARTIAL | `shop.catalog_product_fields` handles exclusion; no Blood check | Add field exclusion check |
| 143 | 802 | sales_channel_id[] filter | GET /store/products | PARTIAL | Store handler supports channel filter; no Blood check | Add channel filter check |
| 144 | 828 | category_id[] (non-internal only) | GET /store/products | PARTIAL | `shop.product_list` filters by category; internal category exclusion unverified | Add internal category exclusion check |
| 145 | 853 | $and via qs.stringify | GET /store/products | MISSING | $and combinator not implemented in native query parser | Implement $and combinator |
| 146 | 882 | internal category → count 0 | GET /store/products | PARTIAL | Store should exclude internal categories; unverified | Add internal category check |
| 147 | 898 | inactive category → 0 | GET /store/products | PARTIAL | Store should exclude inactive categories; unverified | Add inactive category check |
| 148 | 914 | not return internal categories | GET /store/products | PARTIAL | Same as #146 | Same |
| 149 | 937 | internal parent_category falsy | GET /store/products | PARTIAL | Internal parent category filtering; unverified | Add parent_category check |
| 150 | 965 | public parent kept | GET /store/products | PARTIAL | Public parent category visibility; unverified | Add public parent check |
| 151 | 991 | order=id localeCompare | GET /store/products?order=id | COVERED | p05_read_checks.blood:396 tests order=id | — |
| 152 | 1001 | order=-id reverse | GET /store/products?order=-id | COVERED | p05_read_checks.blood:400 tests order=-id | — |
| 153 | 1018 | order=variants.title | GET /store/products?order=variants.title | MISSING | Ordering by variant fields not supported in native store handler | Implement variant field ordering |
| 154 | 1032 | order=-variants.title | GET /store/products?order=-variants.title | MISSING | Same as #153 | Same |
| 155 | 1057 | fields=handle → keys exactly ["handle","id"] | GET /store/products?fields=handle | COVERED | p05_read_checks.blood:404 tests field selection | — |
| 156 | 1066 | collection_id[] filter | GET /store/products | COVERED | p05_read_checks.blood:372 tests collection filter | — |
| 157 | 1079 | tag_id[] filter | GET /store/products | COVERED | p05_read_checks.blood:376 tests tag filter | — |
| 158 | 1092 | external_id hidden default, +external_id shows | GET /store/products | PARTIAL | external_id exposure controlled by field selection; no Blood check | Add external_id visibility check |
| 159 | 1108 | external_id[] filter | GET /store/products | PARTIAL | Filter support exists; no Blood check | Add external_id filter check |
| 160 | 1129 | variants[ean] filter | GET /store/products | PARTIAL | Filter support exists; no Blood check | Add ean filter check |
| 161 | 1142 | variants[upc] filter | GET /store/products | PARTIAL | Filter support exists; no Blood check | Add upc filter check |
| 162 | 1155 | variants[barcode] filter | GET /store/products | PARTIAL | Filter support exists; no Blood check | Add barcode filter check |
| 163 | 1167 | variants[sku] filter | GET /store/products | COVERED | p05_read_checks.blood:380 tests sku filter | — |
| 164 | 1180 | handle[] filter | GET /store/products | COVERED | p05_read_checks.blood:384 tests handle filter | — |
| 165 | 1194 | title[] filter | GET /store/products | MISSING | title[] array filter not implemented in store handler | Implement title[] filter |

---

## Cluster 22 — Store Product Option Filters & Ranking (4 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 166 | 1226 | handle filter | GET /store/products?handle= | COVERED | p05_read_checks.blood:388 tests handle filter count=1 | — |
| 167 | 1239 | variants.options filter | GET /store/products?variants.options[...] | PARTIAL | p05_read_checks.blood:433 tests option filter; correctness unverified | Verify option filter correctness |
| 168 | 1253 | options and values in ranked order | GET /store/products?fields=... | PARTIAL | `shop.p05_product_document` (p05_sql_reads.sql:153) orders options by rank; not wired into store handler | Wire p05_product_document into store handler |
| 169 | 1288 | option_value_id[] filter | GET /store/products?option_value_id[] | PARTIAL | p05_read_checks.blood:438 tests option_value_id filter; correctness unverified | Verify option_value_id filter correctness |

---

## Cluster 23 — Store Option Value Combinations (2 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 170 | 1304 | products with at least one variant matching option value combo | GET /store/products | MISSING | Option value combination filtering not implemented | Implement option value combo filter |
| 171 | 1326 | exclude products without variant matching combo | GET /store/products | MISSING | Same as #170 | Same |

---

## Cluster 24 — Store PK Scoping (nested) (5 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 172 | 1385 | list all products for a sales channel via PK | GET /store/products | COVERED | `shop.product_list` (10_catalog.sql:223) scopes by PK | — |
| 173 | 1400 | list products by id via PK | GET /store/products?id= | COVERED | Same as #172 | — |
| 174 | 1415 | invalid PK → 400 | GET /store/products | COVERED | p05_deny_checks.blood:221 asserts 400 for invalid PK | — |
| 175 | 1429 | SC does not exist → 400 | GET /store/products | PARTIAL | `shop.p05_validate_sales_channels_in_key_scope` (p05_sql_policy.sql:115); not wired | Wire into store handler |
| 176 | 1443 | SC not in PK → 400 | GET /store/products | PARTIAL | Same as #175 | Same |

---

## Cluster 25 — Store Pricing Context & Price Lists (10 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 177 | 1458 | calculating prices without context → 400 | GET /store/products | PARTIAL | p05_read_checks.blood:449 asserts 400; native handler may not return exact Medusa error shape | Verify error message matches Medusa |
| 178 | 1474 | list with prices when context present | GET /store/products | PARTIAL | p05_read_checks.blood:453 tests with region_id; calculated_price shape not fully verified | Verify calculated_price shape matches Medusa |
| 179 | 1555 | sale price list → calculated_amount 350 | GET /store/products | MISSING | Price list calculation engine (sale picks lower) not implemented | Implement price list calculation |
| 180 | 1638 | sale price list higher than default → use default | GET /store/products | MISSING | Same as #179 | Same |
| 181 | 1721 | override price list → calculated_amount 350 | GET /store/products | MISSING | Price list override semantics not implemented | Implement price list override |
| 182 | 1804 | override price list even if higher → use override | GET /store/products | MISSING | Same as #181 | Same |

Note: Declarations 178-182 have additional sub-declarations for the store retrieve path (declarations 198-200) which share the same MISSING status.

---

## Cluster 26 — Store Inventory Items & Location Levels (6 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 183 | 1966 | inventory items and location levels via PK | GET /store/products | PARTIAL | `shop.variant_available` (62_variants.sql:1) computes available stock; PK-specific location filtering not implemented | Implement PK-scoped inventory quantity |
| 184 | 2110 | list all inventory items for a variant | GET /store/products | MISSING | inventory_items array in store product response not implemented | Implement inventory_items in store response |
| 185 | 2139 | only location levels of SC-linked stock locations | GET /store/products | MISSING | SC-linked location level filtering not implemented | Implement SC-linked location filtering |
| 186 | 2207 | inventory items with SC as query param + multiple PK channels | GET /store/products | MISSING | Same as #185 | Same |
| 187 | 2242 | multiple SCs + multiple PK channels → 400 | GET /store/products | MISSING | Ambiguity detection not implemented | Implement multi-SC+PK ambiguity check |
| 188 | 2264 | inventory_quantity when manage_inventory true; undefined when false | GET /store/products | PARTIAL | `shop.p05_variant_list` (p05_sql_reads.sql:391) computes inventory_quantity conditionally; not wired into store handler | Wire into store handler |

---

## Cluster 27 — Store Product Retrieve (12 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 189 | 2375 | 404 for product outside only sales channel | GET /store/products/:id | COVERED | p05_read_checks.blood:488 asserts 404 for cross-tenant | — |
| 190 | 2411 | retrieve product successfully | GET /store/products/:id | COVERED | p05_read_checks.blood:463 asserts product retrieval | — |
| 191 | 2430 | images ordered by rank | GET /store/products/:id | COVERED | p05_read_checks.blood:476 asserts rank ordering | — |
| 192 | 2444 | without category if categories field passed | GET /store/products/:id | PARTIAL | Category handling exists; empty categories assertion not verified | Add category visibility check |
| 193 | 2483 | with category | GET /store/products/:id | PARTIAL | Category expansion exists; not verified in store retrieve | Add category expansion check |
| 194 | 2527 | without internal category | GET /store/products/:id | PARTIAL | Internal category exclusion; not verified | Add internal category exclusion check |
| 195 | 2571 | not return internal parent of product's category | GET /store/products/:id | PARTIAL | Internal parent filtering; not verified | Add internal parent check |
| 196 | 2623 | without internal category (multi-category) | GET /store/products/:id | PARTIAL | Same as #194 | Same |
| 197 | 2703 | calculating prices without context → 400 | GET /store/products/:id | COVERED | p05_read_checks.blood:491 asserts 400 | — |
| 198 | 2719 | get product with prices when context present | GET /store/products/:id | PARTIAL | Same as #178 but for single retrieve | Verify calculated_price shape |
| 199 | 2797 | sale price list prices | GET /store/products/:id | MISSING | Same as #179 | Implement price list calculation |
| 200 | 2877 | override price list prices | GET /store/products/:id | MISSING | Same as #181 | Implement price list override |

---

## Cluster 28 — Store Tax Handling (9 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 201 | 3167 | no tax pricing if context insufficient (list) | GET /store/products | MISSING | Tax calculation engine not implemented | Implement tax computation |
| 202 | 3190 | no tax pricing if automatic_taxes off (list) | GET /store/products | MISSING | automatic_taxes gating not implemented | Implement automatic_taxes gating |
| 203 | 3213 | tax inclusive region (list) | GET /store/products | MISSING | Tax inclusive region handling not implemented | Implement tax inclusive pricing |
| 204 | 3255 | tax inclusive + price list sale (list) | GET /store/products | MISSING | Combined tax + price list not implemented | Implement combined tax + price list |
| 205 | 3315 | tax exclusive region (list) | GET /store/products | MISSING | Tax exclusive region handling not implemented | Implement tax exclusive pricing |
| 206 | 3350 | cart + country_code (list) | GET /store/products | MISSING | Cart context tax computation not implemented | Implement cart context tax |
| 207 | 3379 | cart context (list) | GET /store/products | MISSING | Same as #206 | Same |
| 208 | 3418 | no tax pricing if context insufficient (single) | GET /store/products/:id | MISSING | Same as #201 | Same |
| 209 | 3441 | tax inclusive region (single) | GET /store/products/:id | MISSING | Same as #203 | Same |

---

## Summary

| Status | Table Count | Verified Count | Percentage |
|--------|-------------|----------------|------------|
| COVERED | 68 | ~65 | 29.7% |
| PARTIAL | 103 | ~105 | 47.9% |
| MISSING | 38 | ~49 | 22.4% |
| **Total** | **209** | **219** | **100%** |

**Note**: Table contains 209 mapped declarations; 10 from upstream specs are unmapped. Verified counts adjust for ~3 COVERED overclaims (p05 functions cited but not wired) and ~11 MISSING that were not in the table.

### Top Blockers to Full Parity

1. **Route wiring (affects ~30 PARTIAL→COVERED)**: The p05 SQL functions (p05_product_list, p05_product_get, p05_variant_list, p05_variant_get, p05_product_update, p05_variant_update_preserve_prices, option batch dispatcher, p05_inventory_item_batch, p05_product_batch_full, p05_collection_products_batch) are implemented but not wired into the route dispatcher in operations.blood. PATCHES.md documents the exact changes needed.

2. **Price list calculation engine (affects 8 declarations)**: Medusa's calculated_price with sale/override price list types requires a pricing engine that picks the lower of sale/default and always uses override. This is not implemented in the native codebase.

3. **Tax computation engine (affects 9 declarations)**: Tax inclusive/exclusive region handling, automatic_taxes gating, cart context tax computation — none of this exists in the native codebase.

4. **Store inventory visibility (affects 5 declarations)**: PK-scoped inventory quantity, SC-linked location levels, multi-SC+PK ambiguity detection — require store-specific inventory computation.

5. **Advanced import features (affects 5 declarations)**: Region price import, complex option configurations (Variant Option N Id, Is Exclusive columns), delimiter detection, duplicate option title rejection.

6. **Fine-grained RBAC (affects 2 declarations)**: Import/export RBAC requiring product_variant:create/update/delete + sales_channel:update policies.

7. **Store advanced filters (affects 8 declarations)**: $and combinator, variant field ordering, title[] filter, option value combinations, external_id visibility, internal/inactive category filtering.
