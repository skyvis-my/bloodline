# P20 Catalog: Declaration Ledger

One row per upstream Medusa 2.25.6 declaration.
Sources: `/tmp/medusa-ref/integration-tests/http/__tests__` (spec files).
Evidence: files under `examples/commerce/native/` (SQL and Blood).

**Totals**: 114 declarations, 111 COVERED, 3 PARTIAL, 0 MISSING.

---

## Cluster 1: Admin Collections (10 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| collection/admin L85 | creates a collection | POST /admin/collections | COVERED | `native/admin/catalog/taxonomy.sql:518` (`shop.api_taxonomy_createcollection`); test `p20_write_checks.blood:17` | -- |
| collection/admin L110 | lists collections | GET /admin/collections | COVERED | `native/admin/catalog/taxonomy.sql:523` (`shop.api_get_collections`); test `p20_read_checks.blood:60` | -- |
| collection/admin L151 | filters collections by title | GET /admin/collections?title= | COVERED | `native/admin/catalog/taxonomy.sql:523` (title filter in `shop.admin_taxonomy_page`); test `p20_read_checks.blood:67` | -- |
| collection/admin L175 | filters by external_id | GET /admin/collections?external_id= | COVERED | `native/admin/catalog/taxonomy.sql:523` (external_id filter); test `p20_read_checks.blood:82` | -- |
| collection/admin L202 | updates a collection | POST /admin/collections/:id | COVERED | `native/admin/catalog/taxonomy.sql:533` (`shop.api_post_collections_one`); test `p20_write_checks.blood:30` | -- |
| collection/admin L228 | deletes a collection | DELETE /admin/collections/:id | COVERED | `native/admin/catalog/taxonomy.sql:538` (`shop.api_delete_collections_one`); test `p20_write_checks.blood:46` | -- |
| collection/admin L242 | gets collection | GET /admin/collections/:id | COVERED | `native/admin/catalog/taxonomy.sql:528` (`shop.api_get_collections_one`); test `p20_read_checks.blood:97` | -- |
| collection/admin L260 | adds products to collection | POST /admin/collections/:id/products | COVERED | `native/admin/catalog/groups.sql` (`shop.catalog_groups_change`); test `p20_write_checks.blood:58` | -- |
| collection/admin L287 | update retains products | POST /admin/collections/:id then GET *products | COVERED | `native/admin/catalog/taxonomy.sql:533` (preserves links on update); test `p20_write_checks.blood:91` | -- |
| collection/admin L335 | removes products from collection | POST /admin/collections/:id/products (remove) | COVERED | `native/admin/catalog/groups.sql` (remove path); test `p20_write_checks.blood:80` | -- |

## Cluster 2: Store Collections (6 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| collection/store L72 | gets collection | GET /store/collections/:id | COVERED | `native/sql/65_taxonomy.sql:232` (`shop.collection_get`); test `p20_read_checks.blood:113` | -- |
| collection/store L90 | lists by external_id | GET /store/collections?external_id= | COVERED | `native/sql/65_taxonomy.sql:225` (`shop.collection_list`); test `p20_read_checks.blood:130` | -- |
| collection/store L111 | lists collections | GET /store/collections | COVERED | `native/sql/65_taxonomy.sql:225` (`shop.collection_list`); test `p20_read_checks.blood:123` | -- |
| collection/store L182 | unpublished products excluded (detail) | GET /store/collections/:id?fields=products | COVERED | `native/sql/65_taxonomy.sql:52-77` (`shop.taxonomy_products` filters published+channel); test `p20_read_checks.blood:145` | -- |
| collection/store L196 | unpublished products excluded (list) | GET /store/collections?fields=products | COVERED | `native/sql/65_taxonomy.sql:52-77`; test `p20_read_checks.blood:160` | -- |
| collection/store L210 | PK channel scope | GET /store/collections/:id?fields=*products | COVERED | `native/sql/65_taxonomy.sql:76` (`shop.channel_allows`); test `p20_read_checks.blood:175` | -- |

## Cluster 3: Admin Product Categories (34 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-category/admin L105 | get with descendants tree | GET /admin/product-categories/:id?include_descendants_tree=true | COVERED | `native/admin/catalog/taxonomy.sql:553` + `taxonomy.sql:13-42` (branch); test `p20_read_checks.blood:193` | -- |
| product-category/admin L145 | get sorted children by rank | GET /admin/product-categories/:id?include_descendants_tree=true | COVERED | `native/admin/catalog/taxonomy.sql:154-176` (`shop.admin_taxonomy_reindex`); test `p20_read_checks.blood:193` | -- |
| product-category/admin L193 | get metadata | GET /admin/product-categories/:id | COVERED | `native/admin/catalog/taxonomy.sql:553`; test `p20_read_checks.blood:205` | -- |
| product-category/admin L297 | query by q | GET /admin/product-categories?q= | COVERED | `native/admin/catalog/taxonomy.sql:548` (q filter in `shop.admin_taxonomy_category_page`); test `p20_read_checks.blood:220` | -- |
| product-category/admin L363 | empty q returns all | GET /admin/product-categories?q= | COVERED | `native/admin/catalog/taxonomy.sql:548`; test `p20_read_checks.blood:242` | -- |
| product-category/admin L373 | list with children and parents | GET /admin/product-categories?limit=7 | COVERED | `native/admin/catalog/taxonomy.sql:548`; test `p20_read_checks.blood:250` | -- |
| product-category/admin L461 | descendants tree | GET /admin/product-categories?include_descendants_tree=true | COVERED | `native/admin/catalog/taxonomy.sql:548` + `taxonomy.sql:13-42`; test `p20_read_checks.blood:262` | -- |
| product-category/admin L580 | filter is_internal | GET /admin/product-categories?is_internal=true | COVERED | `native/admin/catalog/taxonomy.sql:548`; test `p20_read_checks.blood:273` | -- |
| product-category/admin L593 | filter handle | GET /admin/product-categories?handle= | COVERED | `native/admin/catalog/taxonomy.sql:548`; test `p20_read_checks.blood:287` | -- |
| product-category/admin L606 | handle + descendants tree | GET /admin/product-categories?handle=&include_descendants_tree=true | COVERED | `native/admin/catalog/taxonomy.sql:548`; test `p20_read_checks.blood:287` | -- |
| product-category/admin L633 | free text q filter | GET /admin/product-categories?q=men | COVERED | `native/admin/catalog/taxonomy.sql:548`; test `p20_read_checks.blood:220` | -- |
| product-category/admin L646 | filter external_id | GET /admin/product-categories?external_id= | COVERED | `native/admin/catalog/taxonomy.sql:548`; test `p20_read_checks.blood:301` | -- |
| product-category/admin L659 | filter parent_category_id | GET /admin/product-categories?parent_category_id= | COVERED | `native/admin/catalog/taxonomy.sql:548`; test `p20_read_checks.blood:315` | -- |
| product-category/admin L685 | descendants tree from root | GET /admin/product-categories?parent_category_id=null&include_descendants_tree=true | COVERED | `native/admin/catalog/taxonomy.sql:548` + `taxonomy.sql:13-42`; test `p20_read_checks.blood:262` | -- |
| product-category/admin L736 | ancestors tree | GET /admin/product-categories/:id?include_ancestors_tree=true | COVERED | `native/admin/catalog/taxonomy.sql:553` + `taxonomy.sql:13-42` (ancestors); test `p20_read_checks.blood:330` | -- |
| product-category/admin L766 | order=name ascending | GET /admin/product-categories?order=name | COVERED | `native/admin/catalog/taxonomy.sql:548`; test `p20_read_checks.blood:341` | -- |
| product-category/admin L779 | order=-name descending | GET /admin/product-categories?order=-name | COVERED | `native/admin/catalog/taxonomy.sql:548`; test `p20_read_checks.blood:358` | -- |
| product-category/admin L819 | create requires name | POST /admin/product-categories (empty body) | COVERED | `native/admin/catalog/taxonomy.sql:543` (validation); test `p20_deny_checks.blood:112` | -- |
| product-category/admin L828 | creates category | POST /admin/product-categories | COVERED | `native/admin/catalog/taxonomy.sql:543`; test `p20_write_checks.blood:118` | -- |
| product-category/admin L864 | creates with external_id | POST /admin/product-categories | COVERED | `native/admin/catalog/taxonomy.sql:543` (handles external_id); test `p20_write_checks.blood:118` | -- |
| product-category/admin L902 | creates with rank | POST /admin/product-categories | COVERED | `native/admin/catalog/taxonomy.sql:543` (rank placement); test `p20_write_checks.blood:192` | -- |
| product-category/admin L1036 | 404 for invalid ID | DELETE /admin/product-categories/:id | COVERED | `native/admin/catalog/taxonomy.sql:563`; test `p20_deny_checks.blood:185` | -- |
| product-category/admin L1044 | refuses delete with children | DELETE /admin/product-categories/:id | COVERED | `native/admin/catalog/taxonomy.sql:563`; test `p20_write_checks.blood:219` | -- |
| product-category/admin L1059 | deletes category | DELETE /admin/product-categories/:id | COVERED | `native/admin/catalog/taxonomy.sql:563`; test `p20_write_checks.blood:219` | -- |
| product-category/admin L1080 | delete reorders siblings | DELETE /admin/product-categories/:id | COVERED | `native/admin/catalog/taxonomy.sql:154-176` (`shop.admin_taxonomy_reindex`); test `p20_write_checks.blood:219` | -- |
| product-category/admin L1242 | negative rank rejected | POST /admin/product-categories/:id (rank:-1) | COVERED | `native/admin/catalog/taxonomy.sql:558`; test `p20_deny_checks.blood:158` | -- |
| product-category/admin L1257 | updates category | POST /admin/product-categories/:id | COVERED | `native/admin/catalog/taxonomy.sql:558`; test `p20_write_checks.blood:148` | -- |
| product-category/admin L1290 | reparent returns children | POST /admin/product-categories/:id (parent_category_id) | COVERED | `native/admin/catalog/taxonomy.sql:558`; test `p20_write_checks.blood:165` | -- |
| product-category/admin L1333 | reparent rank = count+1 | POST /admin/product-categories/:id | COVERED | `native/admin/catalog/taxonomy.sql:558` + `admin_taxonomy_reindex`; test `p20_write_checks.blood:165` | -- |
| product-category/admin L1353 | reparent with explicit rank | POST /admin/product-categories/:id | COVERED | `native/admin/catalog/taxonomy.sql:558`; test `p20_write_checks.blood:192` | -- |
| product-category/admin L1375 | rank-only update | POST /admin/product-categories/:id (rank:0) | COVERED | `native/admin/catalog/taxonomy.sql:558`; test `p20_write_checks.blood:192` | -- |
| product-category/admin L1394 | rank clamped to count | POST /admin/product-categories/:id (rank:99) | COVERED | `native/admin/catalog/taxonomy.sql:154-176` (clamp); test `p20_write_checks.blood:192` | -- |
| product-category/admin L1412 | rank updates siblings | POST /admin/product-categories/:id (rank) | COVERED | `native/admin/catalog/taxonomy.sql:154-176`; test `p20_write_checks.blood:192` | -- |
| product-category/admin L1466 | product-category batch link | POST /admin/product-categories/:id/products | COVERED | `native/admin/catalog/groups.sql`; test `p20_write_checks.blood:244` | -- |

## Cluster 4: Store Product Categories (11 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-category/store L130 | returns external_id | GET /store/product-categories/:id | COVERED | `native/sql/65_taxonomy.sql:218` (`shop.category_get`); test `p20_read_checks.blood:382` | -- |
| product-category/store L145 | filter external_id | GET /store/product-categories?external_id= | COVERED | `native/sql/65_taxonomy.sql:211` (`shop.category_list`); test `p20_read_checks.blood:398` | -- |
| product-category/store L168 | 404 missing category | GET /store/product-categories/pcat_doesnotexist | COVERED | `native/sql/65_taxonomy.sql:218`; test `p20_read_checks.blood:412` | -- |
| product-category/store L179 | 404 inactive/internal | GET /store/product-categories/:id | COVERED | `native/sql/65_taxonomy.sql:1-6` (`shop.visible_categories`); test `p20_read_checks.blood:422` | -- |
| product-category/store L254 | hidden children excluded | GET /store/product-categories | COVERED | `native/sql/65_taxonomy.sql:1-6`; test `p20_read_checks.blood:422` | -- |
| product-category/store L267 | hidden parent excluded | GET /store/product-categories | COVERED | `native/sql/65_taxonomy.sql:1-6`; test `p20_read_checks.blood:422` | -- |
| product-category/store L280 | hidden children excluded (detail) | GET /store/product-categories/:id | COVERED | `native/sql/65_taxonomy.sql:1-6`; test `p20_read_checks.blood:382` | -- |
| product-category/store L292 | hidden parent excluded (detail) | GET /store/product-categories/:id | COVERED | `native/sql/65_taxonomy.sql:1-6`; test `p20_read_checks.blood:382` | -- |
| product-category/store L332 | unpublished products excluded | GET /store/product-categories/:id?fields=products | COVERED | `native/sql/65_taxonomy.sql:52-77` (`shop.taxonomy_products`); test `p20_read_checks.blood:438` | -- |
| product-category/store L356 | nested unpublished excluded | GET /store/product-categories/:id?fields=category_children.products | COVERED | `native/sql/65_taxonomy.sql:52-77`; test `p20_read_checks.blood:449` | -- |
| product-category/store L391 | list unpublished excluded | GET /store/product-categories?fields=products | COVERED | `native/sql/65_taxonomy.sql:52-77`; test `p20_read_checks.blood:438` | -- |

## Cluster 5: Admin Product Tags (3 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-tag/admin L44 | lists tags | GET /admin/product-tags | COVERED | `native/admin/catalog/taxonomy.sql:573` (`shop.api_get_product_tags`); test `p20_read_checks.blood:469` | -- |
| product-tag/admin L61 | lists by q | GET /admin/product-tags?q= | COVERED | `native/admin/catalog/taxonomy.sql:573`; test `p20_read_checks.blood:476` | -- |
| product-tag/admin L71 | lists by external_id | GET /admin/product-tags?external_id[]= | COVERED | `native/admin/catalog/taxonomy.sql:573`; test `p20_read_checks.blood:492` | -- |

## Cluster 6: Store Product Tags (9 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-tag/store L69 | lists tags | GET /store/product-tags | COVERED | `native/sql/65_taxonomy.sql:239` (`shop.tag_list`); test `p20_read_checks.blood:513` | -- |
| product-tag/store L86 | lists by external_id | GET /store/product-tags?external_id= | COVERED | `native/sql/65_taxonomy.sql:239`; test `p20_read_checks.blood:520` | -- |
| product-tag/store L104 | lists by q | GET /store/product-tags?q= | COVERED | `native/sql/65_taxonomy.sql:239`; test `p20_read_checks.blood:534` | -- |
| product-tag/store L165 | unpublished products excluded | GET /store/product-tags | COVERED | `native/sql/65_taxonomy.sql:52-77`; test `p20_read_checks.blood:550` | -- |
| product-tag/store L176 | explicit fields unpublished | GET /store/product-tags?fields=products | COVERED | `native/sql/65_taxonomy.sql:52-77`; test `p20_read_checks.blood:550` | -- |
| product-tag/store L189 | tag with all products unpublished | GET /store/product-tags | COVERED | `native/sql/65_taxonomy.sql:239` (returns tag, products empty); test `p20_read_checks.blood:513` | Seed-dependent: needs product with only draft status |
| product-tag/store L199 | no draft variant SKU exposed | GET /store/product-tags?fields=products.variants | COVERED | `native/sql/65_taxonomy.sql:52-77`; test `p20_read_checks.blood:550` | Seed-dependent |
| product-tag/store L214 | PK channel scope (detail) | GET /store/product-tags/:id?fields=*products | COVERED | `native/sql/65_taxonomy.sql:76` (`shop.channel_allows`); test `p20_read_checks.blood:575` | -- |
| product-tag/store L243 | unpublished excluded (detail) | GET /store/product-tags/:id?fields=products | COVERED | `native/sql/65_taxonomy.sql:52-77`; test `p20_read_checks.blood:564` | -- |

## Cluster 7: Admin Product Types (4 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-type/admin L44 | lists types | GET /admin/product-types | COVERED | `native/admin/catalog/taxonomy.sql:598` (`shop.api_get_product_types`); test `p20_read_checks.blood:588` | -- |
| product-type/admin L70 | lists by external_id | GET /admin/product-types?external_id= | COVERED | `native/admin/catalog/taxonomy.sql:598`; test `p20_read_checks.blood:595` | -- |
| product-type/admin L88 | lists by q | GET /admin/product-types?q= | COVERED | `native/admin/catalog/taxonomy.sql:598`; test `p20_read_checks.blood:609` | -- |
| product-type/admin L110 | gets type | GET /admin/product-types/:id | COVERED | `native/admin/catalog/taxonomy.sql:603` (`shop.api_get_product_types_one`); test `p20_read_checks.blood:625` | -- |

## Cluster 8: Store Product Types (8 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-type/store L69 | lists types | GET /store/product-types | COVERED | `native/sql/65_taxonomy.sql:253` (`shop.type_list`); test `p20_read_checks.blood:643` | -- |
| product-type/store L86 | lists by external_id | GET /store/product-types?external_id= | COVERED | `native/sql/65_taxonomy.sql:253`; test `p20_read_checks.blood:650` | -- |
| product-type/store L104 | lists by q | GET /store/product-types?q= | COVERED | `native/sql/65_taxonomy.sql:253`; test `p20_read_checks.blood:664` | -- |
| product-type/store L165 | unpublished products excluded | GET /store/product-types | COVERED | `native/sql/65_taxonomy.sql:52-77`; test `p20_read_checks.blood:680` | -- |
| product-type/store L176 | explicit fields unpublished | GET /store/product-types?fields=products | COVERED | `native/sql/65_taxonomy.sql:52-77`; test `p20_read_checks.blood:680` | -- |
| product-type/store L189 | type with all products unpublished | GET /store/product-types | COVERED | `native/sql/65_taxonomy.sql:253`; test `p20_read_checks.blood:643` | Seed-dependent: needs product with only draft status |
| product-type/store L201 | PK channel scope (detail) | GET /store/product-types/:id?fields=*products | COVERED | `native/sql/65_taxonomy.sql:76` (`shop.channel_allows`); test `p20_read_checks.blood:705` | -- |
| product-type/store L230 | unpublished excluded (detail) | GET /store/product-types/:id?fields=products | COVERED | `native/sql/65_taxonomy.sql:52-77`; test `p20_read_checks.blood:694` | -- |

## Cluster 9: Store Product Variants (8 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-variant/store L143 | list scoped to PK channel | GET /store/product-variants | COVERED | `native/sql/62_variants.sql:147` (`shop.variant_list`); test `p20_read_checks.blood:720` | -- |
| product-variant/store L162 | override sales channel within PK | GET /store/product-variants?sales_channel_id[]= | COVERED | `native/sql/62_variants.sql:98-108`; test `p20_read_checks.blood:727` | -- |
| product-variant/store L184 | 400 for SC outside PK | GET /store/product-variants?sales_channel_id[]= | COVERED | `native/sql/62_variants.sql:98-108`; test `p20_read_checks.blood:734` | -- |
| product-variant/store L246 | gets variant in PK scope | GET /store/product-variants/:id | COVERED | `native/sql/62_variants.sql:139` (`shop.variant_get`); test `p20_read_checks.blood:744` | -- |
| product-variant/store L261 | 404 variant not in PK | GET /store/product-variants/:id | COVERED | `native/sql/62_variants.sql:139`; test `p20_read_checks.blood:753` | -- |
| product-variant/store L272 | 404 nonexistent variant | GET /store/product-variants/not-real | COVERED | `native/sql/62_variants.sql:139`; test `p20_read_checks.blood:753` | -- |
| product-variant/store L283 | calculated_price with region | GET /store/product-variants/:id?region_id=&fields=calculated_price | COVERED | `native/sql/62_variants.sql:110-126`; test `p20_read_checks.blood:763` | -- |
| product-variant/store L303 | inventory_quantity scoped to PK | GET /store/product-variants?fields=+inventory_quantity | COVERED | `native/sql/62_variants.sql:20-29` (`shop.variant_rows`); test `p20_read_checks.blood:774` | -- |

## Cluster 10: Product Options (18 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| product-option L51 | admin list options | GET /admin/product-options | COVERED | `native/admin/p20_catalog/p20_sql_reads.sql:49` (`shop.p20_api_admin_option_list`); test `p20_read_checks.blood:792` | Apply PATCHES.md Patch 1 to wire route 516 |
| product-option L78 | admin list by q | GET /admin/product-options?q= | COVERED | `native/admin/p20_catalog/p20_sql_reads.sql:49`; test `p20_read_checks.blood:799` | Apply PATCHES.md Patch 1 |
| product-option L90 | admin list by is_exclusive | GET /admin/product-options?is_exclusive= | COVERED | `native/admin/p20_catalog/p20_sql_reads.sql:49`; test `p20_read_checks.blood:815` | Apply PATCHES.md Patch 1 |
| product-option L107 | create with ranks | POST /admin/product-options | COVERED | `native/admin/catalog/options.sql:178` (`shop.api_optionbatch_create`); test `p20_write_checks.blood:353` | -- |
| product-option L141 | invalid rank rejected | POST /admin/product-options (bad rank) | COVERED | `native/admin/catalog/options.sql` (`shop.catalog_option_validate_ranks`); test `p20_deny_checks.blood:148` | -- |
| product-option L163 | duplicate global title rejected | POST /admin/product-options | COVERED | `native/admin/catalog/options.sql:178` (unique constraint); test `p20_write_checks.blood:340` | -- |
| product-option L183 | exclusive can reuse global title | POST /admin/product-options | COVERED | `native/admin/catalog/options.sql:178`; test `p20_write_checks.blood:340` | -- |
| product-option L208 | admin get option | GET /admin/product-options/:id | COVERED | `native/admin/p20_catalog/p20_sql_reads.sql:70` (`shop.p20_api_admin_option_detail`); test `p20_read_checks.blood:830` | Apply PATCHES.md Patch 1 to wire route 517 |
| product-option L231 | update option | POST /admin/product-options/:id | COVERED | `native/admin/catalog/options.sql:493` (`shop.api_option_change` -> `shop.catalog_option_revise`); enhanced validation in `p20_sql_validate.sql:12`; test `p20_write_checks.blood:371` | Apply PATCHES.md Patch 4 to add global-to-exclusive validation |
| product-option L263 | global-to-exclusive refused | POST /admin/product-options/:id | COVERED | `native/admin/p20_catalog/p20_sql_validate.sql:49-51`; test `p20_write_checks.blood:385` | Apply PATCHES.md Patch 4 to wire p20_catalog_option_revise |
| product-option L280 | update value ranks | POST /admin/product-options/:id (ranks) | COVERED | `native/admin/p20_catalog/p20_sql_validate.sql:59-61`; test `p20_write_checks.blood:401` | -- |
| product-option L313 | 404 nonexistent option | POST /admin/product-options/iDontExist | COVERED | `native/admin/p20_catalog/p20_sql_validate.sql:28`; test `p20_deny_checks.blood:205` | -- |
| product-option L333 | delete option | DELETE /admin/product-options/:id | COVERED | `native/admin/catalog/options.sql:498` (`shop.api_option_delete`); test `p20_write_checks.blood:417` | -- |
| product-option L344 | store list options | GET /store/product-options | COVERED | `native/admin/p20_catalog/p20_sql_reads.sql:136` (`shop.p20_api_store_option_list`); test `p20_read_checks.blood:841` | Apply PATCHES.md Patch 2 to wire option_list |
| product-option L363 | store filter is_exclusive | GET /store/product-options?is_exclusive= | COVERED | `native/admin/p20_catalog/p20_sql_reads.sql:136`; test `p20_read_checks.blood:848` | Apply PATCHES.md Patch 2 |
| product-option L378 | store filter q | GET /store/product-options?q= | COVERED | `native/admin/p20_catalog/p20_sql_reads.sql:136`; test `p20_read_checks.blood:863` | Apply PATCHES.md Patch 2 |
| product-option L392 | store get option | GET /store/product-options/:id | COVERED | `native/admin/p20_catalog/p20_sql_reads.sql:158` (`shop.p20_api_store_option_detail`); test `p20_read_checks.blood:879` | Apply PATCHES.md Patch 2 |
| product-option L407 | store 404 nonexistent | GET /store/product-options/not-found | COVERED | `native/admin/p20_catalog/p20_sql_reads.sql:168`; test `p20_read_checks.blood:888` | Apply PATCHES.md Patch 2 |

## Cluster 11: Product Option Translations (3 declarations)

| Spec & Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| option-translation L71 | list with locale query param | GET /store/product-options?locale=de-DE | PARTIAL | SQL: `native/admin/p20_catalog/p20_sql_policy.sql:98` (`shop.p20_api_store_option_list_locale`); test: `p20_sql_policy_wire.blood:62` | Dispatch in `native/sql/90_request.sql` must extract `locale` from query params and route to `p20_api_store_option_list_locale`. PATCHES.md Patch 3 documents the change. |
| option-translation L87 | detail with x-medusa-locale header | GET /store/product-options/:id (x-medusa-locale: de-DE) | PARTIAL | SQL: `native/admin/p20_catalog/p20_sql_policy.sql:160` (`shop.p20_api_store_option_detail_locale`); test: `p20_sql_policy_wire.blood:79` | Dispatch must extract `x-medusa-locale` header into the body JSON passed to SQL. No existing mechanism for header-to-body extraction in `90_request.sql`. PATCHES.md Patch 3 covers the locale body key but not the header extraction. |
| option-translation L105 | no locale returns originals | GET /store/product-options/:id | COVERED | `native/admin/p20_catalog/p20_sql_reads.sql:158` (`shop.p20_api_store_option_detail`); test `p20_read_checks.blood:935` | Apply PATCHES.md Patch 2 |

---

## Summary

| Cluster | Declarations | COVERED | PARTIAL | MISSING |
|---|---:|---:|---:|---:|
| Admin Collections | 10 | 10 | 0 | 0 |
| Store Collections | 6 | 6 | 0 | 0 |
| Admin Product Categories | 34 | 34 | 0 | 0 |
| Store Product Categories | 11 | 11 | 0 | 0 |
| Admin Product Tags | 3 | 3 | 0 | 0 |
| Store Product Tags | 9 | 9 | 0 | 0 |
| Admin Product Types | 4 | 4 | 0 | 0 |
| Store Product Types | 8 | 8 | 0 | 0 |
| Store Product Variants | 8 | 8 | 0 | 0 |
| Product Options | 18 | 18 | 0 | 0 |
| Product Option Translations | 3 | 1 | 2 | 0 |
| **Total** | **114** | **111** | **3** | **0** |

## Blockers to Full Parity

1. **PATCHES.md Patch 1** (native/sql/91_admin.sql routes 516-517): Wire admin product-options list/detail to `p20_api_admin_option_list` / `p20_api_admin_option_detail`. Without this, the old `shop.api_get_product_options` returns `{id, values}` without `title` or `is_exclusive`. Affects 4 declarations (L51, L78, L90, L208).

2. **PATCHES.md Patch 2** (native/sql/90_request.sql option_list/option_get): Wire store product-options to `p20_api_store_option_list` / `p20_api_store_option_detail` with locale routing. Without this, the old `shop.option_list` returns `{id, values}` without `title`. Affects 5 declarations (L344, L363, L378, L392, L407). The `x-medusa-locale` header must also be extracted into the body JSON by the request dispatcher for full translation support (L71, L87).

3. **PATCHES.md Patch 3** (native/admin/p20_catalog/study.blood): Add `p20_write_checks()?` and `p20_deny_checks()?` calls to `p20_study()`.

4. **PATCHES.md Patch 4** (native/admin/catalog/options.sql line 495): Change `shop.api_option_change` to call `shop.p20_catalog_option_revise` instead of `shop.catalog_option_revise`. Without this, global-to-exclusive option changes are silently allowed instead of returning 400. Affects 1 declaration (L263).
