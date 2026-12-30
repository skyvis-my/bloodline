# P13 Implementation Ledger - Inventory Items, Levels, Exports and Reservations

## Upstream declarations: 60 total (56 HTTP-relevant)

| Spec file | Declarations | HTTP | Non-HTTP |
|---|---:|---:|---:|
| inventory/admin/inventory.spec.ts | 31 | 30 | 1 |
| inventory/admin/inventory-export.spec.ts | 5 | 5 | 0 |
| reservations/admin/reservations.spec.ts | 24 | 21 | 3 |

## Existing implementation (pre-P13)

All core CRUD operations were already implemented in:
- `native/admin/catalog/inventory.sql` - Inventory item CRUD, reservation CRUD
- `native/admin/catalog/levels.sql` - Location level CRUD, batch operations
- `native/admin/catalog/imports.sql` - Basic inventory export

### COVERED capabilities (from 02-native-audit.md)

1. GET /admin/inventory-items/:id/location-levels - list levels
2. POST /admin/inventory-items/location-levels/batch - cross-item batch
3. POST /admin/inventory-items/:id/location-levels/batch - per-item batch
4. DELETE /admin/inventory-items/:id/location-levels/:id - delete level
5. POST /admin/inventory-items/:id/location-levels/:id - update level
6. POST /admin/inventory-items/:id/location-levels - create level
7. GET /admin/inventory-items - list with filters
8. GET /admin/inventory-items/:id - retrieve with levels
9. POST /admin/inventory-items - create with location_levels
10. POST /admin/inventory-items/:id - update fields
11. DELETE /admin/inventory-items/:id - soft-delete with checks
12. POST /admin/reservations - create with stock check
13. POST /admin/reservations/:id - update quantity/description
14. DELETE /admin/reservations/:id - restore stock
15. GET /admin/reservations - list with filters
16. GET /admin/reservations/:id - retrieve one

### PARTIAL capability

17. POST /admin/inventory-items/export - basic export exists but lacks:
    - Per-location CSV columns
    - Variant barcode/ean/upc columns
    - Fan-out per linked variant
    - Location filter from query params
    - Notification on completion

## P13 sql_policy additions

This lane's role is **IMPLEMENTER - sql_policy**: authorization and policy behavior.

### Audit result

All authorization and policy enforcement for this lane is already implemented:

1. **Route-level policies** in `admin/operations.blood`:
   - `.Managed(.Inventory)` for inventory item CRUD and reservation endpoints
   - `.Extended(.Levelbatch)` for batch location level operations
   - `.Extended(.Dataexports)` for inventory export
   - `.Managed(.GetInventoryItemsIdLocationLevels)` for location level listing

2. **Tenant scoping** in SQL functions:
   - All `shop.api_*` functions accept `t text` (tenant ID) parameter
   - Functions filter by `metadata->>'tenant' = t` on all relations
   - External IDs resolved via `shop.pid(t, rid)` to physical IDs scoped to tenant

3. **Policy enforcement**:
   - Reservation blocking before item deletion (`shop.catalog_retire_inventory`)
   - Stock protection on level deletion with Medusa-matching error messages
   - Insufficient stock checks with proper 400/409 responses
   - Order stock protection before destructive operations
   - Batch size limits (max 8 operations)
   - Force flag requirement for deleting stocked levels

### Files created

- `native/admin/p13_inventory/p13_sql_policy.sql` - Documents existing authorization model
- `native/admin/p13_inventory/p13_sql_policy_wire.blood` - Documents policy wiring
- Updated `native/admin/p13_inventory/smoke.blood` - Verifies admin access and denial

### Missing export behaviors (unchanged)

The 5 MISSING behaviors from 02-native-audit.md remain as functional gaps in the export pipeline:
1. Per-location CSV columns
2. Variant barcode/ean/upc columns
3. Fan-out per linked variant
4. Location filter in export
5. Notification on completion

These require changes to the shared `shop.catalog_export` function in `native/admin/catalog/imports.sql`, which is outside this lane's file ownership boundaries. See `PATCHES.md` for proposed changes.

## Coverage summary

| Category | Count |
|---|---|
| COVERED (authorization/policy) | All 16 CRUD capabilities + export authorization |
| PARTIAL (export format) | 1 capability with 5 missing format features |
| IMPLEMENTED (P13 sql_policy) | Authorization audit documentation |
| MISSING (requires integrator) | 5 export format enhancements (see PATCHES.md) |

Authorization and policy behavior: fully covered. Export format enhancements: documented in PATCHES.md for serial integrator.
