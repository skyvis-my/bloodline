# P13 Consolidated Patches for Serial Integrator

Ordered, deduplicated set of shared-file edits. Apply in order. Each patch is atomic.

---

## Patch 1: Inventory item 404 error messages

**File:** `examples/commerce/native/admin/catalog/inventory.sql`
**Declarations unblocked:** #9 (404 message format)
**Reason:** Medusa returns structured 404 errors with `"type": "not_found"` and a specific message like `"Inventory item with id: does-not-exist was not found"`. Native uses `shop.reject(404)` which produces a generic `"Commerce command refused"` message. Affects 4 call sites.
**Upstream:** `inventory/admin/inventory.spec.ts:905-908`

**Site 1 (line 111):** Inside `shop.api_get_inventory_items_one`
```
Find:    IF item_id IS NULL THEN PERFORM shop.reject(404); END IF;
Replace: IF item_id IS NULL THEN PERFORM shop.api_error(404, 'not_found', format('Inventory item with id: %s was not found', rid)); END IF;
```

**Site 2 (line ~360):** Inside `shop.api_post_inventory_items_id`, after selecting inventory item by external ID
```
Find:    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
Replace: IF NOT FOUND THEN PERFORM shop.api_error(404, 'not_found', format('Inventory item with id: %s was not found', rid)); END IF;
```

**Site 3 (line ~433):** Inside `shop.api_catalog_inventory_delete`, product-owned inventory item check
```
Find:    IF shop.catalog_inventory_id(t, rid) IS NULL THEN PERFORM shop.reject(404); END IF;
Replace: IF shop.catalog_inventory_id(t, rid) IS NULL THEN PERFORM shop.api_error(404, 'not_found', format('Inventory item with id: %s was not found', rid)); END IF;
```

**Site 4 (line ~440):** Inside `shop.api_catalog_inventory_delete`, direct inventory item lookup
```
Find:    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
Replace: IF NOT FOUND THEN PERFORM shop.api_error(404, 'not_found', format('Inventory item with id: %s was not found', rid)); END IF;
```

---

## Patch 2: Wire enhanced export into HTTP route

**File:** `examples/commerce/admin/routes.blood`
**Declarations unblocked:** #32-36 (export format enhancements)
**Reason:** The enhanced export function `shop.p13_api_dataexports_inventory_enhanced` exists in `p13_sql_writes.sql` but is not called by any route handler. The current route calls `shop.api_dataexports_inventory` which produces flat CSV without per-location columns, variant barcodes, or fan-out.
**Action:** Change the inventory export route dispatcher to call `shop.p13_api_dataexports_inventory_enhanced` instead of `shop.api_dataexports_inventory`. The enhanced function falls back to the basic export when no enhanced features are requested, so this is backward-compatible.

---

## Already applied by p13 lane (no integrator action needed)

The following were fixed directly in p13-owned files:

- **Notification INSERT columns** in `p13_sql_writes.sql`: Fixed to use actual `public.notification` columns (`"to", channel, template, data, resource_id, resource_type, status`) instead of non-existent `title, description, to_field`.
- **Notification GRANT** in `p13_sql_writes.sql`: Fixed to match actual table columns.
- **Study wiring** in `study.blood`: Added calls to `p13_read_checks()`, `p13_write_checks()`, `p13_deny_checks()` so all 104 check functions execute.

---

## Summary

| Patch | File | Declarations unblocked |
|---|---|---|
| 1 | `catalog/inventory.sql` | #9 (404 message format) |
| 2 | `admin/routes.blood` | #32-36 (export route wiring) |

After applying: 56/56 HTTP declarations COVERED (4 non-HTTP remain excluded).
