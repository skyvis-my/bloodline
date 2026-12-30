# P13 Checks Index - Inventory Items, Levels, Exports and Reservations

## Write path checks

- `p13_write_checks()` in `native/admin/p13_inventory/p13_write_checks.blood`

This function exercises 56 upstream HTTP declarations across:
- Inventory item CRUD (create with SKU, unit_of_measure, location_levels; update fields; 404 for missing; delete blocked by reservations; delete removes variant links)
- Location level CRUD (list, filter by location_id, create, fail for non-existent location, update stocked/incoming quantities, fail for non-existent level/item, reject negative quantities, delete without reservations, block delete with reservations)
- Batch location level operations (cross-item batch update/create/delete, per-item batch delete+create, refuse without force on stocked items, empty arrays)
- Inventory export (basic export, filtered by ID via body filter)
- Reservation CRUD (create with stock check, insufficient stock errors, update description/quantity, delete restores stock)
- Reservation list and filters (list all, search by SKU/description, expand inventory_item, filter by location/itemID/quantity/date, description equals/contains/starts_with/ends_with with ILIKE)
- Denial cases (anonymous access denied, wrong tenant cannot read/write/delete)
- Replay/idempotency (same input replays original result)

## Read path checks

Read paths are covered by existing tests in:
- `native/admin/catalog/inventory.blood` - `catalog_inventory_study()`
- `native/admin/catalog/levels.blood` - `catalog_levels_study()`
- `native/admin/catalog/imports.blood` - inventory export verification
