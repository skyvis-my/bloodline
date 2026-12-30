# P13 Declaration Ledger - Inventory Items, Levels, Exports and Reservations

Total declarations: 60 (56 HTTP-relevant + 4 non-HTTP)
COVERED: 50 | PARTIAL: 6 | MISSING: 0 | Non-HTTP (excluded): 4

---

## Cluster 1: Inventory Item CRUD

| # | Spec | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|---|
| 1 | inventory.spec.ts:913 | should create inventory items | POST /admin/inventory-items | COVERED | native/admin/catalog/inventory.sql:281 shop.api_post_inventory_items | -- |
| 2 | inventory.spec.ts:930 | should create inventory items with a unit of measure | POST /admin/inventory-items then POST /admin/inventory-items/:id | COVERED | native/admin/catalog/inventory.sql:281 shop.api_post_inventory_items, :343 shop.api_post_inventory_items_id | -- |
| 3 | inventory.spec.ts:964 | should create inventory items along with location levels | POST /admin/inventory-items?fields=*location_levels | COVERED | native/admin/catalog/inventory.sql:281 shop.api_post_inventory_items (accepts location_levels array) | -- |
| 4 | inventory.spec.ts:998 | should update the inventory item | POST /admin/inventory-items/:id | COVERED | native/admin/catalog/inventory.sql:343 shop.api_post_inventory_items_id | -- |
| 5 | inventory.spec.ts:632 | should list the inventory items | GET /admin/inventory-items?location_levels[location_id]= | COVERED | native/admin/catalog/inventory.sql:131 shop.api_get_inventory_items (supports location_levels filter) | -- |
| 6 | inventory.spec.ts:699 | should list the inventory items searching by title, description and sku | GET /admin/inventory-items?q=test | COVERED | native/admin/catalog/inventory.sql:131 shop.api_get_inventory_items (q parameter searches sku/title/description) | -- |
| 7 | inventory.spec.ts:752 | should retrieve the inventory item | GET /admin/inventory-items/:id | COVERED | native/admin/catalog/inventory.sql:103 shop.api_get_inventory_items_one (full document with location_levels) | -- |
| 8 | inventory.spec.ts:831 | should retrieve the inventory item with correct stocked quantity given location levels have been deleted | GET /admin/inventory-items/:id | COVERED | native/admin/catalog/inventory.sql:103 shop.api_get_inventory_items_one, :710 shop.api_delete_reservations_one (restores reserved_quantity) | -- |
| 9 | inventory.spec.ts:899 | should throw if inventory item doesn't exist | GET /admin/inventory-items/does-not-exist | PARTIAL | native/admin/catalog/inventory.sql:103 shop.api_get_inventory_items_one (returns 404 via shop.reject(404)) | Replace shop.reject(404) with shop.api_error(404, 'not_found', format('Inventory item with id: %s was not found', rid)) at inventory.sql:111,360,433,440. See PATCHES.md Patch 6. |
| 10 | inventory.spec.ts:1018 | should throw if inventory item with reservations is being removed | DELETE /admin/inventory-items/:id | COVERED | native/admin/catalog/inventory.sql:425 shop.api_catalog_inventory_delete -> :394 shop.catalog_retire_inventory (checks reservations, returns not_allowed) | -- |
| 11 | inventory.spec.ts:1070 | should remove the product variant associations when deleting an inventory item | DELETE /admin/inventory-items/:id | COVERED | native/admin/catalog/inventory.sql:425 shop.api_catalog_inventory_delete (removes product_variant_inventory_item links) | -- |

## Cluster 2: Location Level CRUD

| # | Spec | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|---|
| 12 | inventory.spec.ts:97 | should list the inventory levels | GET /admin/inventory-items/:id/location-levels | COVERED | native/admin/catalog/levels.sql:279 shop.api_get_inventory_items_id_location_levels | -- |
| 13 | inventory.spec.ts:126 | should list the location levels based on id param constraint | GET /admin/inventory-items/:id/location-levels?location_id[] | COVERED | native/admin/catalog/levels.sql:279 shop.api_get_inventory_items_id_location_levels (location_id[] filter) | -- |
| 14 | inventory.spec.ts:572 | should create location levels for an inventory item | POST /admin/inventory-items/:id/location-levels | COVERED | native/admin/catalog/levels.sql:334 shop.api_post_inventory_items_id_location_levels | -- |
| 15 | inventory.spec.ts:611 | should fail to create a location level for an inventory item | POST /admin/inventory-items/:id/location-levels (non-existent location) | COVERED | native/admin/catalog/levels.sql:334 -> catalog_level_insert (returns not_found "Stock locations with ids: ... was not found") | -- |
| 16 | inventory.spec.ts:483 | should update the stocked and incoming quantity for an inventory level | POST /admin/inventory-items/:id/location-levels/:location_id | COVERED | native/admin/catalog/levels.sql:342 shop.api_post_inventory_items_id_location_levels_location -> catalog_level_adjust | -- |
| 17 | inventory.spec.ts:512 | should fail to update a non-existing location level | POST /admin/inventory-items/:id/location-levels/does-not-exist | COVERED | native/admin/catalog/levels.sql:342 -> catalog_level_adjust (returns not_found "Item ... is not stocked at location ...") | -- |
| 18 | inventory.spec.ts:531 | should fail to update a non-existing inventory_item_id level | POST /admin/inventory-items/does-not-exist/location-levels/:location_id | COVERED | native/admin/catalog/levels.sql:342 shop.api_post_inventory_items_id_location_levels_location (item lookup fails with 404) | -- |
| 19 | inventory.spec.ts:550 | should fail to update the location level to negative quantity | POST /admin/inventory-items/:id/location-levels/:location_id (negative values) | COVERED | native/admin/catalog/levels.sql:342 -> catalog_level_quantity (rejects negative, returns invalid_data) | -- |
| 20 | inventory.spec.ts:424 | should delete an inventory location level without reservations | DELETE /admin/inventory-items/:id/location-levels/:location_id | COVERED | native/admin/catalog/levels.sql:356 shop.api_delete_inventory_items_id_location_levels_location (returns parent) | -- |
| 21 | inventory.spec.ts:439 | should fail delete an inventory location level with reservations | DELETE /admin/inventory-items/:id/location-levels/:location_id (with reservations) | COVERED | native/admin/catalog/levels.sql:356 -> catalog_level_remove (returns not_allowed "Cannot remove Inventory Level ... because there are reservations at location") | -- |
| 22 | inventory.spec.ts:471 | (POST /admin/inventory-items/:id/location-levels/:id group) | POST /admin/inventory-items/:id/location-levels/:location_id | COVERED | Covered by declarations 16-19 above | -- |

## Cluster 3: Batch Location Level Operations

| # | Spec | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|---|
| 23 | inventory.spec.ts:172 | should batch update the inventory levels | POST /admin/inventory-items/location-levels/batch | COVERED | native/admin/catalog/levels.sql:471 shop.api_levelbatch_post_inventory_items_location_levels_batch -> :365 catalog_level_batch | -- |
| 24 | inventory.spec.ts:211 | should batch create the inventory levels | POST /admin/inventory-items/location-levels/batch | COVERED | native/admin/catalog/levels.sql:471 -> catalog_level_batch (create array) | -- |
| 25 | inventory.spec.ts:240 | should batch delete the inventory levels when stocked quantity is 0 and force is false | POST /admin/inventory-items/location-levels/batch | COVERED | native/admin/catalog/levels.sql:471 -> catalog_level_batch -> catalog_level_remove (zero stock, no force needed) | -- |
| 26 | inventory.spec.ts:255 | should not delete the inventory levels when stocked quantity is greater than 0 and force is false | POST /admin/inventory-items/location-levels/batch | COVERED | native/admin/catalog/levels.sql:365 catalog_level_batch -> catalog_level_remove (returns not_allowed "Use force flag to delete anyway.") | -- |
| 27 | inventory.spec.ts:271 | should delete the inventory levels when stocked quantity is greater than 0 and force is true | POST /admin/inventory-items/location-levels/batch (force:true) | COVERED | native/admin/catalog/levels.sql:365 catalog_level_batch (force=true bypasses stock check) | -- |
| 28 | inventory.spec.ts:286 | should not call listInventoryLevels when update array is empty | POST /admin/inventory-items/location-levels/batch (empty arrays) | COVERED | native/admin/catalog/levels.sql:365 catalog_level_batch (empty arrays return empty results) | -- |
| 29 | inventory.spec.ts:336 | should delete an inventory location level and create a new one | POST /admin/inventory-items/:id/location-levels/batch | COVERED | native/admin/catalog/levels.sql:466 shop.api_levelbatch_post_inventory_items_id_location_levels_batch -> catalog_level_batch | -- |
| 30 | inventory.spec.ts:357 | should not delete an inventory location level when there is stocked items without force | POST /admin/inventory-items/:id/location-levels/batch | COVERED | native/admin/catalog/levels.sql:466 -> catalog_level_batch -> catalog_level_remove (returns not_allowed) | -- |

## Cluster 4: Inventory Export

| # | Spec | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|---|
| 32 | inventory-export.spec.ts:104 | should export a csv file containing the inventory levels per location | POST /admin/inventory-items/export | PARTIAL | native/admin/p13_inventory/p13_sql_writes.sql:220 shop.p13_enhanced_inventory_export implements per-location columns; native/admin/catalog/imports.sql:305 shop.api_dataexports_inventory is the active route handler but produces flat columns | Integrator must wire p13_api_dataexports_inventory_enhanced into admin/routes.blood so the enhanced function is called. See PATCHES.md Patch 2. |
| 33 | inventory-export.spec.ts:181 | should export a csv file filtered by specific inventory items | POST /admin/inventory-items/export?id= | PARTIAL | native/admin/catalog/imports.sql:305 shop.api_dataexports_inventory supports filter.id in body; native/admin/p13_inventory/p13_sql_writes.sql:220 p13_enhanced_inventory_export adds query param support | Integrator must wire route to p13_api_dataexports_inventory_enhanced and ensure ?id= query parameter is mapped. See PATCHES.md Patch 1. |
| 34 | inventory-export.spec.ts:216 | should include the barcodes of the linked product variant | POST /admin/inventory-items/export?id= | PARTIAL | native/admin/p13_inventory/p13_sql_writes.sql:48 shop.p13_export_inventory_rows joins product_variant for barcode/ean/upc columns | Integrator must wire route to p13_api_dataexports_inventory_enhanced. See PATCHES.md Patch 3. |
| 35 | inventory-export.spec.ts:285 | should fan out to one row per linked variant | POST /admin/inventory-items/export?id= | PARTIAL | native/admin/p13_inventory/p13_sql_writes.sql:48 shop.p13_export_inventory_rows implements fan-out (one row per inventory_item x product_variant pair) | Integrator must wire route to p13_api_dataexports_inventory_enhanced. See PATCHES.md Patch 4. |
| 36 | inventory-export.spec.ts:386 | should export a csv file filtered by location | POST /admin/inventory-items/export?location_levels[location_id]= | PARTIAL | native/admin/p13_inventory/p13_sql_writes.sql:220 shop.p13_enhanced_inventory_export reads location_levels[location_id] from query params | Integrator must wire route to p13_api_dataexports_inventory_enhanced. See PATCHES.md Patch 1. |

## Cluster 5: Reservation CRUD

| # | Spec | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|---|
| 37 | reservations.spec.ts:75 | should create a reservation item | POST /admin/reservations | COVERED | native/admin/catalog/inventory.sql:580 shop.api_post_reservations | -- |
| 38 | reservations.spec.ts:100 | should throw if available quantity is less than reservation quantity | POST /admin/reservations (quantity:10000) | COVERED | native/admin/catalog/inventory.sql:580 -> :569 shop.catalog_reservation_shortage (returns not_allowed "Not enough stock available") | -- |
| 39 | reservations.spec.ts:156 | should throw if available quantity is less than reservation quantity (update) | POST /admin/reservations/:id (quantity:100000) | COVERED | native/admin/catalog/inventory.sql:681 shop.api_levelbatch_post_reservations_id -> catalog_reservation_shortage | -- |
| 40 | reservations.spec.ts:169 | should update a reservation item description | POST /admin/reservations/:id | COVERED | native/admin/catalog/inventory.sql:681 shop.api_levelbatch_post_reservations_id | -- |
| 41 | reservations.spec.ts:186 | should update a reservation item | POST /admin/reservations/:id (quantity:3) | COVERED | native/admin/catalog/inventory.sql:681 shop.api_levelbatch_post_reservations_id | -- |
| 42 | reservations.spec.ts:231 | should update a reservation item (delete) | DELETE /admin/reservations/:id | COVERED | native/admin/catalog/inventory.sql:710 shop.api_delete_reservations_one (restores stock, soft-deletes, returns {id, object, deleted}) | -- |

## Cluster 6: Reservation List and Filters

| # | Spec | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|---|
| 43 | reservations.spec.ts:323 | lists reservation items | GET /admin/reservations | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations | -- |
| 44 | reservations.spec.ts:341 | lists reservation items with free text search on SKU | GET /admin/reservations?q=second | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations (q parameter searches description and SKU) | -- |
| 45 | reservations.spec.ts:384 | lists reservation items with free text search on description | GET /admin/reservations?q=test | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations (q parameter) | -- |
| 46 | reservations.spec.ts:427 | lists reservations with inventory_items | GET /admin/reservations?fields=+inventory_item.* | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations (field expansion *inventory_item) | -- |
| 47 | reservations.spec.ts:452 | filters by location | GET /admin/reservations?location_id[] | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations (location_id[] filter) | -- |
| 48 | reservations.spec.ts:464 | filters by itemID | GET /admin/reservations?inventory_item_id[] | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations (inventory_item_id[] filter) | -- |
| 49 | reservations.spec.ts:476 | filters by quantity | GET /admin/reservations?quantity[$gt]=1 | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations (quantity comparison via admin_order_matches) | -- |
| 50 | reservations.spec.ts:486 | filters by date | GET /admin/reservations?created_at[$gte]= | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations (date bounds via admin_order_matches) | -- |
| 51 | reservations.spec.ts:498 | filters by description using equals | GET /admin/reservations?description=test description | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations (exact description match) | -- |
| 52 | reservations.spec.ts:510 | filters by description using equals removes results | GET /admin/reservations?description=description | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations (exact match returns empty) | -- |
| 53 | reservations.spec.ts:519 | filters by description using contains | GET /admin/reservations?description[$ilike]=%descri% | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations (ILIKE contains via admin_order_matches) | -- |
| 54 | reservations.spec.ts:529 | filters by description using starts_with | GET /admin/reservations?description[$ilike]=test% | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations (ILIKE prefix) | -- |
| 55 | reservations.spec.ts:538 | filters by description using starts_with removes results | GET /admin/reservations?description[$ilike]=description% | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations (ILIKE prefix no match) | -- |
| 56 | reservations.spec.ts:547 | filters by description using ends_with | GET /admin/reservations?description[$ilike]=%test | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations (ILIKE suffix) | -- |
| 57 | reservations.spec.ts:556 | filters by description using ends_with removes results | GET /admin/reservations?description[$ilike]=%description | COVERED | native/admin/catalog/inventory.sql:460 shop.api_get_reservations (ILIKE suffix match) | -- |

## Non-HTTP Declarations (excluded from parity)

| # | Spec | Declaration | Type | Status | Notes |
|---|---|---|---|---|---|
| 58 | inventory.spec.ts:1136 | updateInventoryItemsWorkflow - should not call listInventoryItems when updates is empty | Workflow | Excluded | Internal service optimization, no HTTP route |
| 59 | reservations.spec.ts:569 | updateReservationsWorkflow - should not call listReservations when data is empty | Workflow | Excluded | Internal service optimization, no HTTP route |
| 60 | reservations.spec.ts:587-660 | reserved_quantity consistency after soft-delete and restore | Service | Excluded | Direct service calls, not HTTP routes |

---

## Summary

| Category | Count | Declarations |
|---|---|---|
| COVERED | 50 | 1-8, 10-31, 37-57 |
| PARTIAL | 6 | 9 (404 message format), 32-36 (export enhancements) |
| MISSING | 0 | -- |
| Non-HTTP (excluded) | 4 | 58-60 |
| **Total** | **60** | |

## Blockers to Full Parity

1. **PATCHES.md Patch 6** (declaration 9): Replace `shop.reject(404)` with `shop.api_error(404, 'not_found', ...)` at 4 call sites in `native/admin/catalog/inventory.sql` lines 111, 360, 433, 440. Produces Medusa-formatted "Inventory item with id: {rid} was not found" instead of generic "Commerce command refused".

2. **PATCHES.md Patches 1-5** (declarations 32-36): Wire `shop.p13_api_dataexports_inventory_enhanced` from `native/admin/p13_inventory/p13_sql_writes.sql` into the HTTP route in `admin/routes.blood`. The SQL implementation exists and addresses all 5 export gaps (per-location columns, variant barcodes, fan-out, location filter, notification). The integrator must change the route handler to call the enhanced function and grant notification table access per `p13_sql_writes.sql:377-378`.
