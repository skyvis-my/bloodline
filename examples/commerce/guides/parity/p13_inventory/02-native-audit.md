# p13 Inventory Items, Levels, Exports and Reservations -- Native Audit

Lane scope: inventory/admin/inventory.spec.ts, inventory/admin/inventory-export.spec.ts, reservations/admin/reservations.spec.ts
Upstream declarations: ~60 (31 inventory, 5 export, 24 reservations, minus ~5 internal workflow/service tests not HTTP)
HTTP-relevant declarations: ~55

## Existing SQL functions (shop schema)

These names are taken. Implementers must not duplicate them.

### Inventory items (native/admin/catalog/inventory.sql)
- `shop.catalog_inventory_items(t, rid)` -- tenant-scoped inventory item lookup
- `shop.catalog_inventory_id(t, rid)` -- resolve external ID to physical ID
- `shop.catalog_inventory_location(t, rid)` -- resolve external location ID to physical ID
- `shop.catalog_inventory_document(t, rid, item_id)` -- build full JSON document with location levels
- `shop.catalog_inventory_fields(query)` -- field projection parser
- `shop.catalog_inventory_project(doc, fields)` -- apply field projection
- `shop.catalog_inventory_filter(raw, max_bytes)` -- validate filter arrays
- `shop.catalog_inventory_sku(value)` -- validate SKU format
- `shop.catalog_inventory_count(value, fractional, minimum)` -- validate numeric quantities
- `shop.catalog_inventory_validate(body, creating)` -- validate create/update body
- `shop.catalog_inventory_measurements(body)` -- extract decimal measurements
- `shop.catalog_inventory_native_measurement(value)` -- convert to integer column
- `shop.api_get_inventory_items(t, who, rid, sub_id, third_id, body)` -- GET /admin/inventory-items
- `shop.api_get_inventory_items_one(t, who, rid, sub_id, third_id, body)` -- GET /admin/inventory-items/:id
- `shop.api_post_inventory_items(t, who, rid, sub_id, third_id, body)` -- POST /admin/inventory-items
- `shop.api_post_inventory_items_id(t, who, rid, sub_id, third_id, body)` -- POST /admin/inventory-items/:id
- `shop.catalog_retire_inventory(t, item_id, rid)` -- soft-delete with reservation checks
- `shop.api_catalog_inventory_delete(t, who, rid, sub_id, third_id, body)` -- DELETE /admin/inventory-items/:id
- `shop.catalog_reservation_document(held, item)` -- build reservation JSON
- `shop.api_get_reservations(t, who, rid, sub_id, third_id, body)` -- GET /admin/reservations
- `shop.api_get_reservations_one(t, who, rid, sub_id, third_id, body)` -- GET /admin/reservations/:id
- `shop.catalog_reservation_shortage(item, location, line)` -- stock shortage error
- `shop.api_post_reservations(t, who, rid, sub_id, third_id, body)` -- POST /admin/reservations
- `shop.catalog_reservation_lock(t, rid)` -- lock reservation for update
- `shop.catalog_reservation_move(held, wanted)` -- adjust reserved quantity on level
- `shop.api_levelbatch_post_reservations_id(t, who, rid, sub_id, third_id, body)` -- POST /admin/reservations/:id
- `shop.api_delete_reservations_one(t, who, rid, sub_id, third_id, body)` -- DELETE /admin/reservations/:id

### Location levels (native/admin/catalog/levels.sql)
- `shop.catalog_level_handle(value)` -- validate level/location handle
- `shop.catalog_level_quantity(value, whole)` -- validate numeric quantity
- `shop.catalog_level_doc(level, item, place)` -- build level JSON document
- `shop.catalog_level_rows(t)` -- tenant-scoped level rows
- `shop.catalog_level_parent(t, item)` -- parent inventory item document
- `shop.catalog_level_lock_item(t, item)` -- lock inventory item for level ops
- `shop.catalog_level_insert(t, item, body, whole)` -- insert a new level
- `shop.catalog_level_adjust(t, item, place, body, batch)` -- update existing level
- `shop.catalog_level_remove(t, item, place, by_id, batch, forced)` -- soft-delete level
- `shop.catalog_level_external_location(level)` -- resolve external location ID
- `shop.catalog_stock_level_doc(level, item, place)` -- stock level document
- `shop.api_get_stock_levels(t, who, rid, sub_id, third_id, body)` -- GET /admin/stock-levels
- `shop.api_get_stock_levels_one(t, who, rid, sub_id, third_id, body)` -- GET /admin/stock-levels/:id
- `shop.api_post_stock_levels(t, who, rid, sub_id, third_id, body)` -- POST /admin/stock-levels
- `shop.api_get_inventory_items_id_location_levels(t, who, rid, sub_id, third_id, body)` -- GET /admin/inventory-items/:id/location-levels
- `shop.api_post_inventory_items_id_location_levels(t, who, rid, sub_id, third_id, body)` -- POST /admin/inventory-items/:id/location-levels
- `shop.api_post_inventory_items_id_location_levels_location(t, who, rid, sub_id, third_id, body)` -- POST /admin/inventory-items/:id/location-levels/:location
- `shop.api_delete_inventory_items_id_location_levels_location(t, who, rid, sub_id, third_id, body)` -- DELETE /admin/inventory-items/:id/location-levels/:location
- `shop.catalog_level_batch(t, item, body)` -- batch create/update/delete levels
- `shop.api_levelbatch_post_inventory_items_id_location_levels_batch(t, who, rid, sub_id, third_id, body)` -- POST /admin/inventory-items/:id/location-levels/batch
- `shop.api_levelbatch_post_inventory_items_location_levels_batch(t, who, rid, sub_id, third_id, body)` -- POST /admin/inventory-items/location-levels/batch

### Inventory export (native/admin/catalog/imports.sql)
- `shop.catalog_export_csv(cells)` -- CSV row formatter
- `shop.catalog_export(t, who, body, resource)` -- generic export (products or inventory)
- `shop.api_dataexports_inventory(t, who, rid, sub_id, third_id, body)` -- POST /admin/inventory-items/export

## Existing Blood test files

- `native/admin/catalog/inventory.blood` -- `catalog_inventory_study()`: exercises inventory CRUD, field projection, filtering by sku/id/origin_country/location, tenant isolation, reservation create/update/delete with stock restoration, linked variant cleanup.
- `native/admin/catalog/levels.blood` -- `catalog_levels_study()`: exercises stock-level creation, listing, per-item level CRUD, batch update/delete with force flag, tenant isolation.
- `native/admin/catalog/imports.blood` -- inventory export test: creates export artifact, reads JSON content, verifies id and on_hand fields.

## Per-capability audit

### 1. GET /admin/inventory-items/:id/location-levels
- **Native**: `shop.api_get_inventory_items_id_location_levels` at `levels.sql:279`
- **Response**: `{ inventory_item_id, location_levels, inventory_levels, count, limit, offset }`
- **Rejects**: unknown query params (400), limit>100 or offset>10000 (400), non-existing item (404)
- **Medusa test coverage**: list levels, filter by location_id -- both COVERED
- **Status**: COVERED

### 2. POST /admin/inventory-items/location-levels/batch (cross-item)
- **Native**: `shop.api_levelbatch_post_inventory_items_location_levels_batch` at `levels.sql:471` -> `catalog_level_batch(t, '', body)`
- **Response**: `{ created, updated, deleted }`
- **Rejects**: >8 total operations (400), duplicate pairs (400), non-existing items (404), stocked>0 without force (400 with Medusa-matching message)
- **Medusa test coverage**: batch update, batch create, batch delete (with/without force), empty batch -- all COVERED
- **Status**: COVERED

### 3. POST /admin/inventory-items/:id/location-levels/batch (per-item)
- **Native**: `shop.api_levelbatch_post_inventory_items_id_location_levels_batch` at `levels.sql:466` -> `catalog_level_batch(t, rid, body)`
- **Response**: `{ created, updated, deleted }`
- **Rejects**: same as above
- **Medusa test coverage**: delete+create, refuse without force, add location -- all COVERED
- **Status**: COVERED

### 4. DELETE /admin/inventory-items/:id/location-levels/:id
- **Native**: `shop.api_delete_inventory_items_id_location_levels_location` at `levels.sql:356`
- **Response**: `{ id, deleted, object, parent }`
- **Rejects**: reservations at location (400 with message "Cannot remove Inventory Level ... at Location ... because there are reservations at location"), active order stock (409)
- **Medusa test coverage**: delete without reservations, refuse with reservations -- both COVERED
- **Status**: COVERED

### 5. POST /admin/inventory-items/:id/location-levels/:id (update level)
- **Native**: `shop.api_post_inventory_items_id_location_levels_location` at `levels.sql:342`
- **Response**: `{ location_level, inventory_item }`
- **Rejects**: negative quantities (400, `invalid_data` with per-field messages), non-existing level (404 with "Item ... is not stocked at location ..."), non-existing item (404)
- **Medusa test coverage**: update stocked/incoming, non-existing level 404, non-existing item 404, negative quantity 400 -- all COVERED
- **Status**: COVERED

### 6. POST /admin/inventory-items/:id/location-levels (create level)
- **Native**: `shop.api_post_inventory_items_id_location_levels` at `levels.sql:334`
- **Response**: `{ location_level, inventory_item }`
- **Rejects**: non-existing location (404 with "Stock locations with ids: ... was not found"), duplicate level (409)
- **Medusa test coverage**: create level, fail for non-existing location -- both COVERED
- **Status**: COVERED

### 7. GET /admin/inventory-items (list)
- **Native**: `shop.api_get_inventory_items` at `inventory.sql:131`
- **Response**: `{ inventory_items, count, limit, offset }` with field projection
- **Filters**: q, id[], sku[], origin_country[], mid_code[], hs_code[], material[], requires_shipping, location_levels[location_id][]
- **Ordering**: id, sku, title, created_at, updated_at (ascending/descending)
- **Rejects**: unknown params (400), limit>100 or offset>10000 (400), invalid filter values (400)
- **Medusa test coverage**: list with location filter, search by title/description/sku -- both COVERED
- **Status**: COVERED

### 8. GET /admin/inventory-items/:id (retrieve)
- **Native**: `shop.api_get_inventory_items_one` at `inventory.sql:103`
- **Response**: `{ inventory_item }` with full document including location_levels, stocked_quantity, reserved_quantity
- **Rejects**: non-existing item (404), unknown fields (400)
- **Medusa test coverage**: retrieve with levels and reservations, correct stocked after reservation delete, 404 for missing -- all COVERED
- **Status**: COVERED

### 9. POST /admin/inventory-items (create)
- **Native**: `shop.api_post_inventory_items` at `inventory.sql:281`
- **Response**: `{ inventory_item }` with field projection
- **Accepts**: sku, title, description, origin_country, hs_code, mid_code, material, unit_of_measure, weight, length, height, width, requires_shipping, metadata, thumbnail, location_levels[]
- **Rejects**: invalid fields (400), duplicate SKU on second attempt (409)
- **Medusa test coverage**: create with sku, create with unit_of_measure, create with location_levels -- all COVERED
- **Status**: COVERED

### 10. POST /admin/inventory-items/:id (update)
- **Native**: `shop.api_post_inventory_items_id` at `inventory.sql:343`
- **Response**: `{ inventory_item }`
- **Accepts**: all item fields plus `stock` for direct stock adjustment
- **Rejects**: non-existing item (404), invalid fields (400)
- **Medusa test coverage**: update mid_code and weight -- COVERED
- **Status**: COVERED

### 11. DELETE /admin/inventory-items/:id
- **Native**: `shop.api_catalog_inventory_delete` at `inventory.sql:425`
- **Response**: `{ id, object, deleted }`
- **Rejects**: active reservations with shelf kind (400 with "Cannot remove following inventory item(s) since they have reservations: [...]"), active order stock (409), any reservations (409)
- **Side effects**: removes product_variant_inventory_item links, inventory_levels, then the item itself
- **Medusa test coverage**: refuse with reservations (400), remove variant associations -- both COVERED
- **Status**: COVERED

### 12. POST /admin/reservations (create)
- **Native**: `shop.api_post_reservations` at `inventory.sql:580`
- **Response**: `{ reservation }` with field projection, includes inventory_item expansion
- **Accepts**: id, inventory_item_id, location_id, line_item_id, description, quantity (shelf mode) or id, product_id, quantity (counter mode)
- **Rejects**: insufficient stock (400/409 with "Not enough stock available for item ... at location ..."), non-existing item (404), non-existing location (404), invalid fields (400)
- **Medusa test coverage**: create reservation, insufficient stock error -- both COVERED
- **Status**: COVERED

### 13. POST /admin/reservations/:id (update)
- **Native**: `shop.api_levelbatch_post_reservations_id` at `inventory.sql:681`
- **Response**: `{ reservation }`
- **Accepts**: quantity, description
- **Rejects**: insufficient stock for increased quantity (400/409), order-kind reservations (409), invalid fields (400)
- **Medusa test coverage**: insufficient stock, update description, update quantity -- all COVERED
- **Status**: COVERED

### 14. DELETE /admin/reservations/:id
- **Native**: `shop.api_delete_reservations_one` at `inventory.sql:710`
- **Response**: `{ id, object, deleted, reservation: { ..., restored: true } }`
- **Side effects**: restores reserved quantity on inventory level, soft-deletes reservation
- **Medusa test coverage**: delete and verify 404 on re-read -- COVERED
- **Status**: COVERED

### 15. GET /admin/reservations (list)
- **Native**: `shop.api_get_reservations` at `inventory.sql:460`
- **Response**: `{ reservations, count, limit, offset }` with field projection
- **Default fields**: id, quantity, created_at, updated_at, product_id, inventory_item_id, location_id, line_item_id, description, metadata, inventory_item
- **Filters**: location_id, inventory_item_id, line_item_id, created_by, q (searches description and SKU), description (exact), description[$like]/[$ilike]/[$re], quantity[$eq]/[$ne]/[$gt]/[$gte]/[$lt]/[$lte], created_at and updated_at bounds
- **Medusa test coverage**: list all, search by SKU, search by description, list with inventory_items, filter by location/itemID/quantity/date/description (equals, contains, starts_with, ends_with) -- all COVERED via `admin_order_matches` supporting ilike
- **Status**: COVERED

### 16. GET /admin/reservations/:id (retrieve)
- **Native**: `shop.api_get_reservations_one` at `inventory.sql:546`
- **Response**: `{ reservation }` with optional `*inventory_item.location_levels` expansion
- **Rejects**: non-existing reservation (404), unsupported fields (400)
- **Status**: COVERED

### 17. POST /admin/inventory-items/export
- **Native**: `shop.api_dataexports_inventory` at `imports.sql:305` -> `shop.catalog_export(t, who, body, 'inventory')`
- **Response**: `{ transaction_id, export: { id, resource, subject, format, fields, filter, batch_size, row_count, bytes, artifact_id, created_at } }`
- **Supported fields**: id, title, stock, available, reserved, on_hand, levels
- **Supported filters**: filter.id, filter.title (body field only)
- **Formats**: csv, json
- **Medusa test coverage**:
  - Export CSV with per-location columns -- MISSING. Native produces flat columns (id, title, stock, available, reserved, on_hand, levels). Medusa produces dynamic per-location columns like "Location [Location 1] Stocked Quantity", "Location [Location 1] Reserved Quantity", "Location [Location 1] Available Quantity".
  - Export filtered by inventory item ID -- PARTIAL. Native supports `filter.id` in body. Medusa test passes `?id=` as query parameter. The route accepts BodyQuery, but `catalog_export` reads `body->'filter'->>'id'`, not query-level `id`.
  - Export with variant barcodes -- MISSING. Native export does not join product variants or include barcode/ean/upc columns.
  - Export fan-out per linked variant -- MISSING. Native produces one row per inventory item. Medusa produces one row per (inventory item, linked variant) pair.
  - Export filtered by location -- MISSING. Native `catalog_export` only supports `filter.id` and `filter.title`. No location_levels[location_id] filter.
  - Notification after export -- MISSING. Medusa test expects a notification record with title "Inventory export" and file URL. Native creates a workflow_execution and upload artifact but no notification.
- **Status**: PARTIAL

## Summary

| Category | Count |
|---|---|
| COVERED | 16 capabilities (all inventory CRUD, levels, reservations, and basic export) |
| PARTIAL | 1 (inventory export: ID filter works via body but not query param) |
| MISSING | 5 concrete absent behaviors |

## Five concrete absent behaviors

1. **Per-location CSV columns in inventory export** -- Medusa generates dynamic columns like "Location [Location 1] Stocked Quantity" for each tenant location. Native export produces only flat item-level columns (id, title, stock, available, reserved, on_hand, levels).

2. **Variant barcode/ean/upc columns in inventory export** -- Medusa includes "Variant Barcode", "Variant Ean", "Variant Upc" columns from linked product variants. Native export does not join variant data.

3. **Fan-out to one row per linked variant in inventory export** -- Medusa produces one CSV row per (inventory_item, product_variant) pair when an item is linked to multiple variants. Native export produces exactly one row per inventory item.

4. **Location filter in inventory export** -- Medusa accepts `?location_levels[location_id]=` query parameter to filter exported items by stock location. Native `catalog_export` only supports `filter.id` and `filter.title`.

5. **Notification on export completion** -- Medusa creates a notification record with title "Inventory export", description "Inventory export completed successfully!", and a file URL pointing to the CSV. Native creates a workflow_execution record and upload artifact but no notification entry.

## Non-HTTP declarations (excluded from parity)

- `updateInventoryItemsWorkflow` internal spy test (inventory.spec.ts) -- workflow service internals, not an HTTP route
- `updateReservationsWorkflow` internal spy test (reservations.spec.ts) -- workflow service internals
- `softDeleteReservationItems` / `restoreReservationItems` cycle tests (reservations.spec.ts) -- direct service method calls, not HTTP routes
