# P05 Product — Upstream Contracts Ledger

> **Lane**: p05 — Product CRUD, variants, import/export, SKU search
> **Role**: Upstream Contract Extractor
> **Source**: Medusa 2.25.6 integration tests at `/tmp/medusa-ref/integration-tests/http/__tests__/product/`
> **Date**: 2026-12-30

## Methodology

Counted every line matching `^\s*(it|test|it\.each|test\.each)\s*\(` in the 8 spec files. `it.skip(` lines are excluded. Plain `it(` inside a `describe.skip` block ARE counted (they exist in variant.spec.ts lines 529/552/575 and product.spec.ts line 4530). Each `it.each` declaration counts as 1 declaration even though it may expand to multiple runtime tests.

**Total declarations found: 219**

| Spec file | Count |
|---|---|
| product/admin/product.spec.ts | 91 |
| product/admin/variant.spec.ts | 20 |
| product/admin/product-import.spec.ts | 8 |
| product/admin/product-imports.spec.ts | 8 |
| product/admin/product-import-rbac.spec.ts | 2 |
| product/admin/product-export.spec.ts | 6 |
| product/admin/product-sku-search.spec.ts | 6 |
| product/store/product.spec.ts | 78 |

---

## Cluster 1 — Admin Product List & Query (28 declarations)

**Spec**: `product/admin/product.spec.ts` lines 150–1236
**Route**: `GET /admin/products`

| # | Line | Name | Method/Path | Request | Asserted response |
|---|------|------|-------------|---------|-------------------|
| 1 | 150 | return products ordered by rank | GET /admin/products | — | images ordered by rank |
| 2 | 167 | return products with all status | GET /admin/products | — | statuses include default/invalid |
| 3 | 189 | return products matching q | GET /admin/products?q=test | q=test | returns all products |
| 4 | 246 | return products with proposed status after POST update | GET /admin/products?status[]=proposed | status[]=proposed | includes updated product |
| 5 | 274 | return products with proposed or published status | GET /admin/products?status[]=published,proposed | status[] | len 2, excludes draft/rejected |
| 6 | 311 | return products filtered by type_id | GET /admin/products?type_id[] | type_id[] | len 2 |
| 7 | 329 | return products filtered by id | GET /admin/products?id[] | id[] | len 2 |
| 8 | 415 | fields=id,status,*tags excludes collection/type | GET /admin/products?fields=id,status,*tags | fields | collection/type NOT expanded |
| 9 | 455 | deleted_at + with_deleted returns soft-deleted | GET /admin/products?deleted_at[$gt]=01-26-1990&with_deleted=true&q=test | filters | count 1 = deletedProduct |
| 10 | 478 | q + limit pagination | GET /admin/products?q=t&limit=2 | limit=2 | len 2 |
| 11 | 489 | q matches description, returns variant prices | GET /admin/products?q=description | q=description | variant prices with price_* ids |
| 12 | 516 | q + offset pagination | GET /admin/products?q=t&offset=1 | offset=1 | len 2 |
| 13 | 527 | list deleted products | GET /admin/products?deleted_at | deleted_at filter | returns deleted |
| 14 | 548 | filter by collection_id[] | GET /admin/products?collection_id[] | collection_id[] | len 1 |
| 15 | 580 | filter by tag_id[] shared instances | GET /admin/products?tag_id[] | tag_id[] | len 2 |
| 16 | 607 | filter by collection + tag | GET /admin/products?collection_id&tag_id | both | len 1 |
| 17 | 628 | is_giftcard=true returns giftcard shape | GET /admin/products?is_giftcard=true | is_giftcard=true | full giftcard incl. opt_/optval_/price usd100 |
| 18 | 716 | is_giftcard=false excludes giftcard | GET /admin/products?is_giftcard=false | is_giftcard=false | len 3, no giftcard |
| 19 | 745 | order=created_at returns child entities | GET /admin/products?order=created_at | order | options/images/variants(prices,options)/tags(ptag_)/type(ptyp_)/collection; proposed has collection:null |
| 20 | 862 | filter by price_list_id[] | GET /admin/products?price_list_id[] | price_list_id[] | count 1 |
| 21 | 894 | filter by sales_channel_id[] | GET /admin/products?sales_channel_id[] | sales_channel_id[] | count 1 |
| 22 | 931 | filter by external_id[] | GET /admin/products?external_id[] | external_id[] | len 1 |
| 23 | 958 | filter by variants[sku] exact match | GET /admin/products?variants[sku]=SKU1234567890123 | sku filter | len 1 exact |
| 24 | 1022 | filter by variants[ean] | GET /admin/products?variants[ean] | ean filter | len 1 |
| 25 | 1086 | filter by variants[upc] | GET /admin/products?variants[upc] | upc filter | len 1 |
| 26 | 1150 | filter by variants[barcode] | GET /admin/products?variants[barcode] | barcode filter | len 1 |
| 27 | 1214 | nonexistent ean/upc/barcode → empty | GET /admin/products?variants[ean/upc/barcode]=nonexistent | filters | len 0 |
| 28 | 1236 | (continuation of 27) | — | — | len 0 |

**Envelope**: `{ products: Product[], count: number, offset: number, limit: number }`

---

## Cluster 2 — Admin Product Get & Fields (7 declarations)

**Spec**: `product/admin/product.spec.ts` lines 1249–1494
**Routes**: `GET /admin/products/:id`, `GET /admin/products/:id/variants`

| # | Line | Name | Method/Path | Request | Asserted response |
|---|------|------|-------------|---------|-------------------|
| 29 | 1249 | returns product with default relations | GET /admin/products/:id | — | keys: id, created_at, updated_at, deleted_at, title, subtitle, description, handle, is_giftcard, status, thumbnail, weight, length, height, width, hs_code, origin_country, mid_code, material, collection_id, type_id, discountable, external_id, metadata, collection, images, options, tags, type, variants; variant has prices; images ranked |
| 30 | 1297 | fields=*variants,*variants.prices | GET /admin/products/:id?fields=*variants,*variants.prices | fields | amount 100 usd |
| 31 | 1314 | fields=title,*variants no auto-expand prices | GET /admin/products/:id?fields=title,*variants | fields | variant.title present, prices undefined |
| 32 | 1367 | variants with inventory_quantity | GET /admin/products/:id/variants?fields=+inventory_quantity | fields | computes 2 (stocked 8@req4 + 4@req2 → min by (8/4,4/2)=2) |
| 33 | 1420 | variants filtered by sku | GET /admin/products/:id/variants?sku=sku-123 | sku | matching variant |
| 34 | 1453 | variants filtered by manage_inventory | GET /admin/products/:id/variants?manage_inventory=true\|false | manage_inventory | filtered variants |
| 35 | 1494 | (variant manage_inventory=false) | — | — | — |

---

## Cluster 3 — Admin Product Create & Update (17 declarations)

**Spec**: `product/admin/product.spec.ts` lines 1552–3085
**Routes**: `POST /admin/products`, `POST /admin/products/:id`

| # | Line | Name | Method/Path | Request body | Asserted response |
|---|------|------|-------------|-------------|-------------------|
| 36 | 1552 | creates product with full shape | POST /admin/products | fixture | 200; prefixes prod_, variant_, price_, opt_, optval_, img_, ptag_, ptyp_, pcol_; handle slugified; status draft; discountable true |
| 37 | 1636 | price rules with region_id | POST /admin/products | `{currency_code:"usd",amount:100,rules:{region_id:"eur"}}` | price has rules |
| 38 | 1693 | discountable:false | POST /admin/products | discountable:false | discountable false |
| 39 | 1803 | giftcard → discountable false | POST /admin/products | is_giftcard:true | discountable false |
| 40 | 1864 | shipping_profile_id persists across updates | POST /admin/products/:id | update | shipping_profile_id unchanged |
| 41 | 1921 | relations/attributes: weight, categories | POST /admin/products/:id?fields=+categories.id | weight:20, categories:[{id}] | weight 20, length null, categories present |
| 42 | 2025 | update prices/tags/status/collection/images/barcode/ean/upc | POST /admin/products/:id | full update | prices replaced, tags replaced, status changed, images replaced, barcode/ean/upc set, allow_backorder false, manage_inventory true |
| 43 | 2157 | variants[] update existing + create new | POST /admin/products/:id | variants with existing id + new | both updated and created |
| 44 | 2240 | images:[] removes all | POST /admin/products/:id | images:[] | images empty |
| 45 | 2291 | update w/o variants keeps prices | POST /admin/products/:id | no variants field | prices unchanged |
| 46 | 2366 | workflow hook rollback restores prices | POST /admin/products/:id | update triggers hook throw | 400 "Product update rejected"; prices restored to prior set |
| 47 | 2399 | metadata: "" deletes key, null sets null | POST /admin/products/:id | metadata | key deleted, null preserved, unlisted preserved |
| 48 | 2437 | recreate variant same sku after delete | POST /admin/products/:id/variants | same sku | inventory_item.inventory.sku relinks |
| 49 | 2530 | manage_inventory:false via product update | POST /admin/products/:id | manage_inventory:false | inventory_items [] but items still 200 |
| 50 | 2649 | sales_channels replace/add/remove | POST /admin/products/:id | sales_channels | correct set |
| 51 | 2748 | two products same channel, sales_channels:[] removes | POST /admin/products/:id | sales_channels:[] | removed; query sales_channel_id[] works |
| 52 | 2825 | status:null → 400 | POST /admin/products/:id | status:null | 400 invalid_data |

---

## Cluster 4 — Admin Inventory Kits & Duplicate Items (3 declarations)

**Spec**: `product/admin/product.spec.ts` lines 2895–3085

| # | Line | Name | Method/Path | Request body | Asserted response |
|---|------|------|-------------|-------------|-------------------|
| 53 | 2895 | inventory kits: explicit items, auto-create, manage_inventory:false | POST /admin/products/:id | variants with inventory_items | explicit req qty; manage_inventory:true auto-creates item req 1; false → items [] |
| 54 | 3025 | duplicate inventory items → 400 | POST /admin/products/:id | duplicate inventory_items | 400 /Cannot associate duplicate inventory items to variant\(s\) \w+/ |
| 55 | 3085 | missing inventory item → 400 | POST /admin/products/:id | does-not-exist | 400 invalid_data "Inventory Items with ids: does-not-exist was not found" |

---

## Cluster 5 — Admin Option Batch & Ranking (9 declarations)

**Spec**: `product/admin/product.spec.ts` lines 3143–3347
**Route**: `POST /admin/products/:id/options/batch`

Setup: beforeEach creates Color[Red,Blue] + Size[L,M] as global options.

| # | Line | Name | Method/Path | Request body | Asserted response |
|---|------|------|-------------|-------------|-------------------|
| 56 | 3143 | add options by ids | POST .../options/batch | add:[ids] | 4 options total |
| 57 | 3175 | remove options by ids | POST .../options/batch | remove:[ids] | 2 options |
| 58 | 3200 | add inline option with values | POST .../options/batch | add:[{title:"new",values:["A","B"]}] | 5 options |
| 59 | 3230 | option ordering by creation + append | POST .../admin/products/:id | ordering:["size","color","Color","new"] | titles in order |
| 60 | 3257 | option ranks | POST .../admin/products/:id | ranks:{Size:0,color:1,Material:2,size:3} | titles ["Size","color","Material","size"]; GET variant still maps baseColor/baseSize |
| 61 | 3290 | option_ids reorder | POST /admin/products/:id | option_ids:[c,s] | reordered |
| 62 | 3307 | ranks for unlinked option → 400 | POST .../admin/products/:id | ranks incl. unlinked | 400 "Cannot rank product options that aren't linked to the product: [Color]" |
| 63 | 3320 | update exclusive option values with ranks | POST .../options/batch | update:[{product_option_id, add:[{value:"medium"}], ranks:{small:0,medium:1,large:2}}] | exclusive values ordered |
| 64 | 3340 | global option ranks → 400 | POST .../options/batch | update global option ranks | 400 "The values of global product options can only be ranked by updating the option itself: [id]"; order unchanged |

---

## Cluster 6 — Admin Soft-Delete, Uniqueness & Relations (8 declarations)

**Spec**: `product/admin/product.spec.ts` lines 3387–3946

| # | Line | Name | Method/Path | Request | Asserted response |
|---|------|------|-------------|---------|-------------------|
| 65 | 3387 | DELETE product → soft-delete | DELETE /admin/products/:id | — | 200 {id, deleted:true}; variant GET falsy |
| 66 | 3442 | exclusive inventory items deleted, shared kept | DELETE /admin/products/:id | — | exclusive item 404, shared item 200 |
| 67 | 3530 | orphan inventory link after product delete | DELETE /admin/products/:id | module-level deleteInventoryItems | product delete OK, remaining item 404 |
| 68 | 3588 | reservation exists → 400 | DELETE /admin/products/:id | — | 400 "Cannot remove following inventory item(s) since they have reservations: [id]" |
| 69 | 3840 | recreate soft-deleted handle OK | POST /admin/products | same handle after delete | OK; then delete OK |
| 70 | 3865 | live duplicate handle → error | POST /admin/products | same handle as live product | "Product with handle: base-product, already exists." |
| 71 | 3885 | collections DELETE + recreate handle | DELETE /admin/collections/:id | — | 200; recreate handle OK; duplicate handle error |
| 72 | 3946 | recreate soft-deleted variant (sku/ean/upc/barcode reuse) | POST /admin/products/:id/variants | same sku/ean/upc/barcode | OK |

---

## Cluster 7 — Admin Variant Delete (3 declarations)

**Spec**: `product/admin/product.spec.ts` lines 3992–4036
**Route**: `DELETE /admin/products/:id/variants/:variant_id`

| # | Line | Name | Method/Path | Asserted response |
|---|------|------|-------------|-------------------|
| 73 | 3992 | successful variant delete | DELETE .../variants/:id | {id, object:"variant", deleted:true, parent:{id: baseProduct.id}} |
| 74 | 4012 | other product's variant → 404 | DELETE .../variants/:id | 404 "Variant with id: X was not found on product with id: Y"; variant persists |
| 75 | 4028 | nonexistent variant id → 200 (idempotent) | DELETE .../variants/:id | 200 {id:"variant_does_not_exist", object:"variant", deleted:true} |

---

## Cluster 8 — Admin Variant Update (2 declarations)

**Spec**: `product/admin/product.spec.ts` lines 4054–4075
**Route**: `POST /admin/products/:id/variants/:variant_id`

| # | Line | Name | Method/Path | Request body | Asserted response |
|---|------|------|-------------|-------------|-------------------|
| 76 | 4054 | title update w/o prices | POST .../variants/:id | title update | prices preserved |
| 77 | 4065 | options update | POST .../variants/:id | options:{size:"small",color:"green"} | 2 option values |

---

## Cluster 9 — Admin Batch Endpoints (6 declarations)

**Spec**: `product/admin/product.spec.ts` lines 4110–4404

| # | Line | Name | Method/Path | Request body | Asserted response |
|---|------|------|-------------|-------------|-------------------|
| 78 | 4110 | POST /admin/products/batch create+update+delete | POST /admin/products/batch | {create:[fixture],update:[{id,...}],delete:[id]} | {created:[1],updated:[1],deleted:{ids:[1]}}; GET shows 3 |
| 79 | 4200 | delete-only batch | POST /admin/products/batch | {delete:[id]} | created/updated [] |
| 80 | 4237 | POST .../variants/batch create+update+delete | POST /admin/products/:id/variants/batch | create/update/delete | 2 variants in DB |
| 81 | 4300 | batch variant update preserves prices | POST .../variants/batch | update with only title | prices unchanged |
| 82 | 4340 | POST /admin/collections/:id/products add+remove | POST /admin/collections/:id/products | {add,remove} | collection products=[published] |
| 83 | 4370 | successive price updates via two batches | POST .../variants/batch | two sequential batches | final amounts 102/202/302 (price row shuffle invariant SUP-1631) |

---

## Cluster 10 — Admin Image-Variant Batch Links (2 declarations)

**Spec**: `product/admin/product.spec.ts` lines 4550–4850

| # | Line | Name | Method/Path | Request body | Asserted response |
|---|------|------|-------------|-------------|-------------------|
| 84 | 4550 | POST .../images/:image_id/variants/batch add+remove | POST /admin/products/:id/images/:image_id/variants/batch | add:[v1,v2]; remove:[v1] | {added:[ids]}; variant1 sees scoped + general images; {removed:[v1]} |
| 85 | 4731 | POST .../variants/:id/images/batch add+remove | POST /admin/products/:id/variants/:id/images/batch | add + remove in one call | {added,removed}; variant1 final 4 images, variant2 only general |

---

## Cluster 11 — Admin Tag Usage (1 declaration, skipped suite)

**Spec**: `product/admin/product.spec.ts` line 4530
**Route**: `GET /admin/products/tag-usage`

| # | Line | Name | Notes |
|---|------|------|-------|
| 86 | 4530 | (inside describe.skip) | Counted per methodology; suite is skipped |

---

## Cluster 12 — Admin Variant Pricing & Default Prices (11 declarations, 3 skipped)

**Spec**: `product/admin/variant.spec.ts` lines 111–432

| # | Line | Name | Method/Path | Request body | Asserted response |
|---|------|------|-------------|-------------|-------------------|
| 87 | 111 | POST variant prices with rules | POST /admin/products/:id/variants/:id | prices:[{currency_code:"usd",amount:1500,rules:{region_id:"na"}}] | response.data exactly {product:{id, variants:[{id, prices:[{amount:1500, currency_code:"usd", rules:{region_id:"na"}}]}]}} |
| 88 | 196 | add price by id keeps existing | POST .../variants/:id | prices with existing + new | usd100 kept + eur4500 added |
| 89 | 248 | replace-all price semantics | POST .../variants/:id | only [dkk8000, eur900] passed | variant.prices length 2 (omitted default-currency prices removed) |

Skipped (describe.skip "variant pricing calculations"):
- 529: calculated_price shape
- 552: original_price shape
- 575: sale price shape

---

## Cluster 13 — Admin Variant Create & Inventory Toggle (6 declarations)

**Spec**: `product/admin/variant.spec.ts` lines 604–837

| # | Line | Name | Method/Path | Request body | Asserted response |
|---|------|------|-------------|-------------|-------------------|
| 90 | 604 | create variant with sku/ean/upc/barcode + prices | POST /admin/products/:id/variants | sku/ean/upc/barcode + usd100+eur200 | found by sku; prices 2 with variant_id |
| 91 | 656 | manage_inventory:false → empty inventory_items | POST .../variants/:id | manage_inventory:false | inventory_items []; items still 200 |
| 92 | 771 | manage_inventory:true auto-creates link | POST .../variants/:id | manage_inventory:true on previously-unmanaged | auto creates link required_quantity 1, inventory.sku = variant.sku, title = variant.title, requires_shipping true |
| 93 | 837 | toggle true twice → idempotent | POST .../variants/:id | manage_inventory:true twice | still 1 link |

---

## Cluster 14 — Admin Variant Inventory-Items CRUD (8 declarations)

**Spec**: `product/admin/variant.spec.ts` lines 892–1234

| # | Line | Name | Method/Path | Request body | Asserted response |
|---|------|------|-------------|-------------|-------------------|
| 94 | 892 | POST inventory-items {} → 400 | POST .../variants/:id/inventory-items | {} | 400 {type:"invalid_data",message:"Invalid request: Field 'required_quantity' is required; Field 'inventory_item_id' is required"} |
| 95 | 909 | POST inventory-items add link | POST .../variants/:id/inventory-items | {inventory_item_id, required_quantity:5} | 200; inventory_items len2 contains req5 |
| 96 | 939 | fractional required_quantity accepted | POST .../variants/:id/inventory-items | required_quantity:0.25 | accepted |
| 97 | 991 | POST inventory-items/:inventory_id {} → 400 | POST .../inventory-items/:id | {} | 400 "Invalid request: Field 'required_quantity' is required" |
| 98 | 1007 | update required_quantity | POST .../inventory-items/:id | required_quantity:10 | len2 contains req10 |
| 99 | 1049 | DELETE inventory-items/:id | DELETE .../inventory-items/:id | — | 200; parent.inventory_items len1, remaining id != deleted |
| 100 | 1155 | batch inventory-items create+update+delete | POST .../variants/inventory-items/batch | {create,update,delete} | per-variant GET verify 2/2/1 links |
| 101 | 1234 | DELETE variant with orphan inventory link | DELETE .../variants/:id | module delete | 200 {id, deleted:true}; remaining only-this-variant item 404 |

---

## Cluster 15 — Admin Product Import (multipart) (8 declarations)

**Spec**: `product/admin/product-import.spec.ts`
**Route**: `POST /admin/products/import` (multipart form field "file"), `POST /admin/products/import/:id/confirm`

| # | Line | Name | Method/Path | Request | Asserted response |
|---|------|------|-------------|---------|-------------------|
| 102 | ~50 | import CSV → transaction | POST /admin/products/import | multipart form "file"=Buffer CSV | {transaction_id, summary:{toCreate:1,toUpdate:1}} |
| 103 | ~80 | confirm import + notification | POST /admin/products/import/:id/confirm | {} | notification.created event; GET /admin/notifications → title:"Product import", description:"Product import of file test.csv completed successfully!" |
| 104 | ~100 | imported product shape | GET /admin/products | — | base updated (handle base-product, status draft, multiline description, options size[large,small]+color[green], tags [baseTag1,baseTag3] exact-order, type/collection objects, 2 variants full prices dkk30/eur45/usd100 & dkk50/eur65/usd200, allow_backorder false manage_inventory true); proposed created (tags by value "new-tag" = NEW tag instances, collection null) |
| 105 | 186 | comma+semicolon delimiter variants | POST /admin/products/import | forEach over delimiter variants | 1 declaration |
| 106 | 477 | categories import | POST /admin/products/import | CSV with categories | summary {0,1}; GET ?fields=*categories → [baseCategory] |
| 107 | 535 | unrelated column → error | POST /admin/products/import | CSV with unrelated column | message 'Invalid column name(s) "Some field"' |
| 108 | 566 | invalid column → error | POST /admin/products/import | invalid-column.csv | message 'Invalid column name(s) "Product field"' |
| 109 | 671–812 | option-meta: Id links, Is Exclusive, global vs exclusive | POST /admin/products/import | various CSVs | Variant Option 1 Id links existing global (is_exclusive false, 1 title=size option); Is Exclusive "false" + no Id → creates global color (exactly 1); duplicate global title via batchProductsWorkflow → "already exists", still 1; no Id/no IsExclusive → per-product exclusive color >=2 |

---

## Cluster 16 — Admin Product Imports (JSON file_key) (8 declarations)

**Spec**: `product/admin/product-imports.spec.ts`
**Route**: `POST /admin/products/imports` (JSON body), `POST /admin/products/imports/:id/confirm`

| # | Line | Name | Method/Path | Request | Asserted response |
|---|------|------|-------------|---------|-------------------|
| 110 | ~50 | import via JSON file_key | POST /admin/products/imports | {file_key, originalname:"test.csv", extension:".csv", size, mime_type:"text/csv"} | {transaction_id, summary} |
| 111 | ~80 | confirm imports | POST /admin/products/imports/:id/confirm | {} | notification |
| 112 | 557 | region-price import | POST /admin/products/imports | CSV with "Variant Price Test region [USD]" 45 | price rules:{region_id: baseRegion.id} + eur 30 rules:{}; len2 |
| 113 | 627 | update region prices | POST /admin/products/imports | "Variant Price USD" 110 + "Variant Price Test Region [USD]" 55 | both rules-correct; len2; summary {0,1} |
| 114 | 711 | nonexistent region → 400 | POST /admin/products/imports | CSV with nonexistent region | 400 contains 'Region with name "nonexistent" not found, used by "variant price nonexistent [eur]"' |
| 115 | 817 | unknown file_key → error | POST /admin/products/imports | unknown file_key | message "An unknown error occurred." |
| 116 | ~750 | unrelated column → error | POST /admin/products/imports | CSV with unrelated column | 'Invalid column name(s) "Some field"' |
| 117 | ~780 | invalid column → error | POST /admin/products/imports | invalid CSV | 'Invalid column name(s) "Product field"' |

---

## Cluster 17 — Admin Product Import RBAC (2 declarations, 8 runtime tests)

**Spec**: `product/admin/product-import-rbac.spec.ts`
**Routes**: `/admin/products/import`, `/admin/products/imports`, `/admin/products/import/fake-transaction/confirm`, `/admin/products/imports/fake-transaction/confirm`
**Env**: ENABLE_RBAC_MODULE=true

| # | Line | Name | Asserted response |
|---|------|------|-------------------|
| 118 | ~30 | it.each: Product Editor (product:read/create/update) → 403 | POST {} → 403; message contains "product_variant" |
| 119 | ~60 | it.each: Catalog Editor (+product_variant:create/update/delete, sales_channel:update) → not 403 | POST {} → status != 403 |

Each `it.each` iterates over 4 routes = 8 runtime tests, but 2 declarations.

---

## Cluster 18 — Admin Product Export (6 declarations)

**Spec**: `product/admin/product-export.spec.ts`
**Route**: `POST /admin/products/export`

| # | Line | Name | Method/Path | Request | Asserted response |
|---|------|------|-------------|---------|-------------------|
| 120 | ~50 | export → transaction_id | POST /admin/products/export | {} | {transaction_id} |
| 121 | ~80 | export notification | POST /admin/products/export | {} | notification: title:"Product export", description:"Product export completed successfully!", file:{url:contains "-product-exports.csv", filename, mimeType:"text/csv"} |
| 122 | ~200 | full export CSV columns | POST /admin/products/export | {} | CSV rows with EXACT column set incl. "Variant Variant Rank":0, "Variant Image 1/2" per-variant, "Variant Option N Id/Name/Value", "Product Tag 1/2" (empty string for absent), "Product Is Giftcard":false, "Variant Manage Inventory":true, empty strings for unset scalars; 3 rows |
| 123 | 620 | region price column | POST /admin/products/export | {} | column "Variant Price Test Region [USD]" 45 next to "Variant Price USD" 100 |
| 124 | 746 | id filter → 1 row | POST /admin/products/export | ?id= | 1 CSV row |
| 125 | 842 | sales_channel_id filter | POST /admin/products/export | ?sales_channel_id= | only channel product; excludes Base/Proposed |

Additional assertion at line 914: array-column alignment — one-image product has Image1 set, Image2/3 ""; three-image product rows share aligned columns.

---

## Cluster 19 — Admin Product SKU Search (6 declarations)

**Spec**: `product/admin/product-sku-search.spec.ts`
**Route**: `GET /admin/products?q=`

| # | Line | Name | Request | Asserted response |
|---|------|------|---------|-------------------|
| 126 | 19 | exact SKU match | q=exact-sku | 1 product w/ variant sku |
| 127 | 73 | partial SKU match | q=TEST-SKU | matches PARTIAL-TEST-SKU-999 |
| 128 | 129 | multi-variant product returns ALL variants | q=matching-sku | product with ALL variants len2 |
| 129 | 193 | title + sku match together | q=term | finds both title-match AND sku-match products; >=2 |
| 130 | 272 | nonexistent → empty | q=nonexistent | len 0 |
| 131 | 314 | case-insensitive | q=lowercase | finds uppercase SKU |

---

## Cluster 20 — Store Publishable-Key & Channel Scoping (7 declarations)

**Spec**: `product/store/product.spec.ts` lines 233–554

| # | Line | Name | Method/Path | Asserted response |
|---|------|------|-------------|-------------------|
| 132 | 233 | PK/channel scoping | GET /store/products | products in PK's channels |
| 133 | 259 | SC param overrides PK channels | GET /store/products?sales_channel_id[] | filtered |
| 134 | 289 | SK not in PK scope | GET /store/products?sales_channel_id[] | 400 "Requested sales channel is not part of the publishable key" |
| 135 | 343 | SC not in PK → 400 | GET /store/products | 400 "Requested sales channel is not part of the publishable key" |
| 136 | 367 | retrieve from channel | GET /store/products/:id | product |
| 137 | 391 | product not in SC → 404 | GET /store/products/:id | 404 |
| 138 | 439 | nonexistent product → 404 | GET /store/products/:id | 404 "Product with id: does-not-exist was not found" |

---

## Cluster 21 — Store Product List Filters (26 declarations)

**Spec**: `product/store/product.spec.ts` lines 554–1346

| # | Line | Name | Method/Path | Request | Asserted response |
|---|------|------|-------------|---------|-------------------|
| 139 | 554 | single-channel: count1 linked, unlinked 404 | GET /store/products | — | count 1; unlinked 404 |
| 140 | 743 | list published only | GET /store/products | — | count 3; q=uniquely → 1 |
| 141 | 773 | images ordered by rank | GET /store/products | — | images ranked |
| 142 | 789 | fields=-variants (admin call) | GET /store/products?fields=-variants | fields | no variants |
| 143 | 802 | sales_channel_id[] filter | GET /store/products | sales_channel_id[] | filtered |
| 144 | 828 | category_id[] (non-internal only) | GET /store/products | category_id[] | only non-internal |
| 145 | 853 | $and via qs.stringify | GET /store/products | $and | combined filters |
| 146 | 882 | internal category → count 0 | GET /store/products | internal category_id | count 0 |
| 147 | 898 | inactive category → 0 | GET /store/products | inactive category | count 0 |
| 148 | 914 | not return internal categories | GET /store/products | — | no internal categories |
| 149 | 937 | internal parent_category falsy | GET /store/products | — | parent_category falsy |
| 150 | 965 | public parent kept | GET /store/products | — | public parent present |
| 151 | 991 | order=id localeCompare | GET /store/products?order=id | order | localeCompare order |
| 152 | 1001 | order=-id reverse | GET /store/products?order=-id | order | reverse |
| 153 | 1018 | order=variants.title | GET /store/products?order=variants.title | order | sorted |
| 154 | 1032 | order=-variants.title | GET /store/products?order=-variants.title | order | reverse sorted |
| 155 | 1057 | fields=handle → keys exactly ["handle","id"] | GET /store/products?fields=handle | fields | keys exactly ["handle","id"] |
| 156 | 1066 | collection_id[] filter | GET /store/products | collection_id[] | filtered |
| 157 | 1079 | tag_id[] filter | GET /store/products | tag_id[] | filtered |
| 158 | 1092 | external_id hidden default, +external_id shows | GET /store/products | fields | hidden by default; +external_id shows |
| 159 | 1108 | external_id[] filter | GET /store/products | external_id[] | filtered |
| 160 | 1129 | variants[ean] filter | GET /store/products | variants[ean] | count 1 |
| 161 | 1142 | variants[upc] filter | GET /store/products | variants[upc] | count 1 |
| 162 | 1155 | variants[barcode] filter | GET /store/products | variants[barcode] | count 1 |
| 163 | 1167 | variants[sku] filter | GET /store/products | variants[sku] | count 1 |
| 164 | 1180 | handle[] filter | GET /store/products | handle[] | two products |
| 165 | 1194 | title[] filter | GET /store/products | title[] | two products |

---

## Cluster 22 — Store Product Option Filters & Ranking (4 declarations)

**Spec**: `product/store/product.spec.ts` lines 1226–1346

| # | Line | Name | Method/Path | Request | Asserted response |
|---|------|------|-------------|---------|-------------------|
| 166 | 1226 | handle filter | GET /store/products?handle= | handle | count 1 |
| 167 | 1239 | variants.options filter | GET /store/products?variants.options[option_id]=&variants.options[value]= | option filter | count 1 |
| 168 | 1253 | options and values in ranked order | GET /store/products?fields=options.title,options.values.value,options.values.rank | fields | options ranked: color[green rank 0], size[small rank 0, large rank 1] |
| 169 | 1288 | option_value_id[] filter | GET /store/products?option_value_id[] | option_value_id[] | count 1 |

---

## Cluster 23 — Store Option Value Combinations (2 declarations)

**Spec**: `product/store/product.spec.ts` lines 1304–1346

| # | Line | Name | Asserted response |
|---|------|------|-------------------|
| 170 | 1304 | products with at least one variant matching option value combo | count 1 |
| 171 | 1326 | exclude products without variant matching combo | count 0 |

---

## Cluster 24 — Store PK Scoping (nested) (5 declarations)

**Spec**: `product/store/product.spec.ts` lines 1385–1455

| # | Line | Name | Asserted response |
|---|------|------|-------------------|
| 172 | 1385 | list all products for a sales channel via PK | count 1 |
| 173 | 1400 | list products by id via PK | count 1 |
| 174 | 1415 | invalid PK → 400 | 400 {message:"A valid publishable key is required...", type:"not_allowed"} |
| 175 | 1429 | SC does not exist → 400 | 400 {message:"Requested sales channel is not part of the publishable key", type:"invalid_data"} |
| 176 | 1443 | SC not in PK → 400 | 400 {message:"Requested sales channel is not part of the publishable key", type:"invalid_data"} |

---

## Cluster 25 — Store Pricing Context & Price Lists (10 declarations)

**Spec**: `product/store/product.spec.ts` lines 1458–1885

| # | Line | Name | Asserted response |
|---|------|------|-------------------|
| 177 | 1458 | calculating prices without context → 400 | 400 {message:"Missing required pricing context to calculate prices - region_id", type:"invalid_data"} |
| 178 | 1474 | list with prices when context present | calculated_price: {id, is_calculated_price_price_list:false, is_calculated_price_tax_inclusive:false, calculated_amount:3000, raw_calculated_amount:{value:"3000",precision:20}, is_original_price_price_list:false, original_amount:3000, currency_code:"usd", calculated_price:{price_list_id:null,...}, original_price:{price_list_id:null,...}} |
| 179 | 1555 | sale price list → calculated_amount 350, original 3000 | is_calculated_price_price_list:true, calculated_amount:350, original_amount:3000, price_list_type:"sale" |
| 180 | 1638 | sale price list higher than default → use default | calculated_amount:3000 (default wins over higher sale) |
| 181 | 1721 | override price list → calculated_amount 350, original 350 | is_calculated_price_price_list:true, is_original_price_price_list:true, both 350, price_list_type:"override" |
| 182 | 1804 | override price list even if higher → use override | calculated_amount:35000, original_amount:35000 (override always wins) |

---

## Cluster 26 — Store Inventory Items & Location Levels (6 declarations)

**Spec**: `product/store/product.spec.ts` lines 1966–2314

| # | Line | Name | Asserted response |
|---|------|------|-------------------|
| 183 | 1966 | inventory items and location levels via PK | variant1 inventory_quantity:23, variant2:0 (pubKeyOne); variant2:2 (pubKeyTwo) |
| 184 | 2110 | list all inventory items for a variant | inventory_items contains both inventory_item_ids |
| 185 | 2139 | only location levels of SC-linked stock locations | levels filtered by SC↔location links |
| 186 | 2207 | inventory items with SC as query param + multiple PK channels | inventory_items present |
| 187 | 2242 | multiple SCs + multiple PK channels → 400 | 400 {message:"Inventory availability cannot be calculated...", type:"invalid_data"} |
| 188 | 2264 | inventory_quantity when manage_inventory true; undefined when false | product1 inventory_quantity:1, manage_inventory:true; product2 manage_inventory:false, inventory_quantity:undefined |

---

## Cluster 27 — Store Product Retrieve (12 declarations)

**Spec**: `product/store/product.spec.ts` lines 2375–2955

| # | Line | Name | Asserted response |
|---|------|------|-------------------|
| 189 | 2375 | 404 for product outside only sales channel | 404 |
| 190 | 2411 | retrieve product successfully | {product:{id, variants:[{id}]}} |
| 191 | 2430 | images ordered by rank | images [{url:"image-one",rank:0},{url:"image-two",rank:1}] |
| 192 | 2444 | without category if categories field passed (no category) | categories:[] |
| 193 | 2483 | with category | categories:[{id}] |
| 194 | 2527 | without internal category | categories:[] |
| 195 | 2571 | not return internal parent of product's category | categories:[publicChild]; parent_category falsy |
| 196 | 2623 | without internal category (multi-category) | categories.length 1, only public |
| 197 | 2703 | calculating prices without context → 400 | 400 "Missing required pricing context..." |
| 198 | 2719 | get product with prices when context present | calculated_price shape same as list |
| 199 | 2797 | sale price list prices | is_calculated_price_price_list:true, calculated_amount:350, original_amount:3000 |
| 200 | 2877 | override price list prices | is_calculated_price_price_list:true, is_original_price_price_list:true, both 350 |

---

## Cluster 28 — Store Tax Handling (9 declarations)

**Spec**: `product/store/product.spec.ts` lines 3167–3467

| # | Line | Name | Asserted response |
|---|------|------|-------------------|
| 201 | 3167 | no tax pricing if context insufficient (list) | calculated_price has no calculated_amount_with_tax/without_tax/original_amount_with_tax/without_tax |
| 202 | 3190 | no tax pricing if automatic_taxes off (list) | same — no tax fields |
| 203 | 3213 | tax inclusive region (list) | calculated_amount:45, calculated_amount_with_tax:45, calculated_amount_without_tax:40.9 |
| 204 | 3255 | tax inclusive + price list sale (list) | calculated_amount:35, original_amount:45, calculated_amount_with_tax:38.5, calculated_amount_without_tax:35, original_amount_with_tax:45, original_amount_without_tax:40.909... |
| 205 | 3315 | tax exclusive region (list) | product1: calculated_amount:30, with_tax:36, without_tax:30; product2: calculated_amount:30, with_tax:30, without_tax:25 |
| 206 | 3350 | cart + country_code (list) | calculated_amount:45, with_tax:45, without_tax:40.9 |
| 207 | 3379 | cart context (list) | same as 206 via cart shipping_address |
| 208 | 3418 | no tax pricing if context insufficient (single) | same — no tax fields |
| 209 | 3441 | tax inclusive region (single) | calculated_amount:45, with_tax:45, without_tax:40.9 |

---

## Skipped Declarations (not counted in 219)

These `it.skip` lines were excluded from the count:

| Spec | Line | Name |
|------|------|------|
| product.spec.ts | 210 | prices-not-in-list |
| product.spec.ts | 354 | discount_condition |
| product.spec.ts | 1777 | variant ranks |
| product.spec.ts | 2843 | variant ordering |
| product.spec.ts | 3755 | price cleanup |
| product.spec.ts | 3791 | price cleanup |
| variant.spec.ts | 156 | (pricing calc) |
| variant.spec.ts | 292 | (pricing calc) |
| variant.spec.ts | 340 | (pricing calc) |
| variant.spec.ts | 432 | (pricing calc) |
| variant.spec.ts | 529 | calculated_price (describe.skip) |
| variant.spec.ts | 552 | original_price (describe.skip) |
| variant.spec.ts | 575 | sale price (describe.skip) |
| store/product.spec.ts | 319 | (PK scoping) |
| store/product.spec.ts | 413 | /store/variants 404 |
| store/product.spec.ts | 466 | (scoping) |
| store/product.spec.ts | 1016 | (ordering) |
| store/product.spec.ts | 1047 | (ordering) |
| store/product.spec.ts | 1055 | (ordering) |
| store/product.spec.ts | 1209 | gift card product |
| store/product.spec.ts | 1218 | non gift card products |
| store/product.spec.ts | 2678 | list only public active categories (describe.skip) |

---

## Response Shape Notes

### Admin Product Default Keys (GET /admin/products/:id)
```
id, created_at, updated_at, deleted_at, title, subtitle, description, handle,
is_giftcard, status, thumbnail, weight, length, height, width, hs_code,
origin_country, mid_code, material, collection_id, type_id, discountable,
external_id, metadata, collection, images, options, tags, type, variants
```
Variant default includes prices. Images ordered by rank.

### Envelope Shapes
- **List**: `{ products: Product[], count, offset, limit }`
- **Single**: `{ product: Product }`
- **Batch**: `{ created: Product[], updated: Product[], deleted: { ids: string[] } }`
- **Variant batch**: `{ created: Variant[], updated: Variant[], deleted: { ids: string[] } }`
- **Image-variant link batch**: `{ added: string[], removed: string[] }`
- **Variant delete**: `{ id, object: "variant", deleted: true, parent: { id } }` (idempotent for nonexistent)
- **Product delete**: `{ id, deleted: true }`
- **Import**: `{ transaction_id, summary: { toCreate, toUpdate } }`
- **Export**: `{ transaction_id }` → notification with `{ title, description, file: { url, filename, mimeType } }`

### Validation Errors
- 400 `{ type: "invalid_data", message: "Invalid request: Field 'X' is required..." }`
- 400 `{ type: "not_allowed", message: "A valid publishable key is required..." }`

### ID Prefixes
`prod_`, `variant_`, `price_`, `opt_`, `optval_`, `img_`, `ptag_`, `ptyp_`, `pcol_`

### Import CSV Columns
- "Product …" prefix for product fields
- "Variant …" prefix for variant fields
- `Variant Option N Id/Name/Value` (N = 1, 2, ...)
- `Variant Price <CURRENCY>` (e.g., "Variant Price USD")
- `Variant Price <Region Name> [<CUR>]` (e.g., "Variant Price Test Region [USD]")
- `Variant Variant Rank`, `Product Category 1`, `Product Image 1..N`
- UNALLOWED_EXPORTED_COLUMNS stripped before import: Product Is Giftcard, Product Created/Updated/Deleted At, Variant Product Id, Variant Created/Updated/Deleted At

### Export CSV Normalization
- DateTime columns → "<DateTime>" placeholder
- ID columns and "Product Category *" → "<ID>" placeholder
- Empty strings for unset scalars

### Store Calculated Price Shape
```
{
  id, is_calculated_price_price_list, is_calculated_price_tax_inclusive,
  calculated_amount, raw_calculated_amount: { value, precision },
  is_original_price_price_list, is_original_price_tax_inclusive,
  original_amount, raw_original_amount: { value, precision },
  currency_code,
  calculated_price: { id, price_list_id, price_list_type, min_quantity, max_quantity },
  original_price: { id, price_list_id, price_list_type, min_quantity, max_quantity }
}
```
Tax fields (only when context sufficient + automatic_taxes on):
`calculated_amount_with_tax`, `calculated_amount_without_tax`, `original_amount_with_tax`, `original_amount_without_tax`

### Notification Workflow
- Import: `notification.created` → title "Product import", description "Product import of file {name} completed successfully!"
- Export: `notification.created` → title "Product export", description "Product export completed successfully!", file.url contains "-product-exports.csv", file.mimeType "text/csv"

### Price Replace Semantics
- POST variant prices: only prices in the request body survive; omitted default-currency prices are deleted (replace-all semantics)
- POST product update w/o variants field: existing variant prices preserved
- POST product update with variants but variant w/o prices field: that variant's prices preserved

### Inventory Link Toggle
- manage_inventory:true on variant → auto-creates inventory_item link with required_quantity:1, inventory.sku = variant.sku, requires_shipping:true
- manage_inventory:false → inventory_items:[] but variant still exists
- Idempotent: toggling true twice → still 1 link

### Option Resolution (Import)
- Variant Option 1 Id column → links existing global option (is_exclusive:false)
- Is Exclusive "false" + no Id → creates new global option
- No Id + no Is Exclusive → per-product exclusive option
- Global option value ranks can only be changed by updating the option itself (not via product option ranks)

### Workflow Hook Rollback
- updateProductsWorkflow.hooks.productsUpdated can throw NOT_ALLOWED
- Results in 400 + prices restored to prior state
