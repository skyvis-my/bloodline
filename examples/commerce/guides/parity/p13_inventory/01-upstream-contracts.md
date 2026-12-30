# P13 Upstream Contracts - Inventory Items, Levels, Exports and Reservations

Source: Medusa 2.25.6 integration-tests/http/__tests__
Pinned commit: 099ee0fc6e36300f7b5d654fbfd157ab573014e9

## Summary

| Spec file | Declarations | HTTP | Non-HTTP |
|---|---:|---:|---:|
| inventory/admin/inventory.spec.ts | 31 | 30 | 1 |
| inventory/admin/inventory-export.spec.ts | 5 | 5 | 0 |
| reservations/admin/reservations.spec.ts | 24 | 21 | 3 |
| **Total** | **60** | **56** | **4** |

---

## Cluster 1: Inventory Item CRUD (10 declarations)

| # | Spec line | Declaration | Method | Path | Request body | Status | Response shape | Notes |
|---|---|---|---|---|---|---|---|---|
| 1 | inventory.spec.ts:913 | should create inventory items | POST | /admin/inventory-items | `{sku:"test-sku"}` | 200 | `{inventory_item:{sku}}` | Simple create |
| 2 | inventory.spec.ts:930 | should create inventory items with a unit of measure | POST | /admin/inventory-items | `{sku,unit_of_measure}` then update `{unit_of_measure}` | 200 | `{inventory_item:{sku,unit_of_measure}}` | Create then update unit_of_measure |
| 3 | inventory.spec.ts:964 | should create inventory items along with location levels | POST | /admin/inventory-items?fields=*location_levels | `{sku,location_levels:[{location_id,stocked_quantity,incoming_quantity}]}` | 200 | `{inventory_item:{sku,location_levels:[{id,inventory_item_id,stocked_quantity,incoming_quantity}]}}` | Nested level creation |
| 4 | inventory.spec.ts:998 | should update the inventory item | POST | /admin/inventory-items/:id | `{mid_code,weight}` | 200 | `{inventory_item:{sku,mid_code,weight}}` | Partial update |
| 5 | inventory.spec.ts:632 | should list the inventory items | GET | /admin/inventory-items?location_levels[location_id]= | (none) | 200 | `{inventory_items:[{id,sku,origin_country,hs_code,mid_code,material,weight,length,height,width,requires_shipping,metadata,location_levels:[{id,inventory_item_id,location_id,stocked_quantity,reserved_quantity,incoming_quantity,metadata,available_quantity}],reserved_quantity,stocked_quantity}],count,offset,limit}` | Filter by location, full shape |
| 6 | inventory.spec.ts:699 | should list the inventory items searching by title, description and sku | GET | /admin/inventory-items?q=test | (none) | 200 | `{inventory_items:[{sku},{description},{title}]}` | Free-text search across title/description/sku |
| 7 | inventory.spec.ts:752 | should retrieve the inventory item | GET | /admin/inventory-items/:id | (none) | 200 | `{inventory_item:{id,sku,origin_country,hs_code,material,mid_code,requires_shipping,weight,length,height,width,stocked_quantity,reserved_quantity,location_levels:[{id,inventory_item_id,location_id,stocked_quantity,reserved_quantity,incoming_quantity,available_quantity,metadata}]}}` | Includes reservation data |
| 8 | inventory.spec.ts:831 | should retrieve the inventory item with correct stocked quantity given location levels have been deleted | GET | /admin/inventory-items/:id | (none) | 200 | `{inventory_item:{id,stocked_quantity,reserved_quantity}}` | After create/reserve/delete reservation cycle |
| 9 | inventory.spec.ts:899 | should throw if inventory item doesn't exist | GET | /admin/inventory-items/does-not-exist | (none) | 404 | `{type:"not_found",message:"Inventory item with id: does-not-exist was not found"}` | 404 error |
| 10 | inventory.spec.ts:1018 | should throw if inventory item with reservations is being removed | DELETE | /admin/inventory-items/:id | (none) | 400 | `{message:"Cannot remove following inventory item(s) since they have reservations: [:id]."}` | Reservation blocks delete |

## Cluster 2: Inventory Item Delete (1 declaration)

| # | Spec line | Declaration | Method | Path | Request body | Status | Response shape | Notes |
|---|---|---|---|---|---|---|---|---|
| 11 | inventory.spec.ts:1070 | should remove the product variant associations when deleting an inventory item | DELETE | /admin/inventory-items/:id | (none) | 200 | `{id,object:"inventory_item",deleted:true}` | Variant inventory_items become empty after delete |

Route handler returns `{id, object:"inventory_item", deleted:true}` on success.

## Cluster 3: Location Level CRUD (11 declarations)

| # | Spec line | Declaration | Method | Path | Request body | Status | Response shape | Notes |
|---|---|---|---|---|---|---|---|---|
| 12 | inventory.spec.ts:97 | should list the inventory levels | GET | /admin/inventory-items/:id/location-levels | (none) | 200 | `{inventory_levels:[{location_id,stocked_quantity}],count:2,offset:0,limit:50}` | Paginated list |
| 13 | inventory.spec.ts:126 | should list the location levels based on id param constraint | GET | /admin/inventory-items/:id/location-levels?location_id[] | (none) | 200 | `{inventory_levels:[{stocked_quantity}]}` | Filter by location_id |
| 14 | inventory.spec.ts:572 | should create location levels for an inventory item | POST | /admin/inventory-items/:id/location-levels | `{location_id,stocked_quantity}` | 200 | `{inventory_item:{location_levels:[...]}}` | Returns parent item with levels |
| 15 | inventory.spec.ts:611 | should fail to create a location level for an inventory item | POST | /admin/inventory-items/:id/location-levels | `{location_id:"does-not-exist",stocked_quantity}` | 404 | `{type:"not_found",message:"Stock locations with ids: does-not-exist was not found"}` | Non-existent location |
| 16 | inventory.spec.ts:483 | should update the stocked and incoming quantity for an inventory level | POST | /admin/inventory-items/:id/location-levels/:location_id | `{stocked_quantity:15,incoming_quantity:5}` | 200 | `{inventory_item:{id,location_levels:[{id,inventory_item_id,location_id,stocked_quantity:15,reserved_quantity:0,incoming_quantity:5,metadata:null}]}}` | Full level shape |
| 17 | inventory.spec.ts:512 | should fail to update a non-existing location level | POST | /admin/inventory-items/:id/location-levels/does-not-exist | `{stocked_quantity,incoming_quantity}` | 404 | `{type:"not_found",message:"Item :id is not stocked at location does-not-exist"}` | 404 |
| 18 | inventory.spec.ts:531 | should fail to update a non-existing inventory_item_id level | POST | /admin/inventory-items/does-not-exist/location-levels/:location_id | `{stocked_quantity,incoming_quantity}` | 404 | `{type:"not_found",message:"Item does-not-exist is not stocked at location :location_id"}` | 404 |
| 19 | inventory.spec.ts:550 | should fail to update the location level to negative quantity | POST | /admin/inventory-items/:id/location-levels/:location_id | `{incoming_quantity:-1,stocked_quantity:-1}` | 400 | `{type:"invalid_data",message:"Invalid request: Value for field 'stocked_quantity' too small, expected at least: '0'; Value for field 'incoming_quantity' too small, expected at least: '0'"}` | Validation |
| 20 | inventory.spec.ts:424 | should delete an inventory location level without reservations | DELETE | /admin/inventory-items/:id/location-levels/:location_id | (none) | 200 | `{id:string,object:"inventory-level",deleted:true,parent:object}` | Returns parent inventory item |
| 21 | inventory.spec.ts:439 | should fail delete an inventory location level with reservations | DELETE | /admin/inventory-items/:id/location-levels/:location_id | (none) | 400 | `{type:"not_allowed",message:"Cannot remove Inventory Level :item_id at Location :location_id because there are reservations at location"}` | Reservation blocks level delete |
| 22 | inventory.spec.ts:471 | (POST /admin/inventory-items/:id/location-levels/:id group) | POST | /admin/inventory-items/:id/location-levels/:location_id | (see #16-19) | various | (see #16-19) | Covered by #16-19 |

## Cluster 4: Batch Location Level Operations (8 declarations)

| # | Spec line | Declaration | Method | Path | Request body | Status | Response shape | Notes |
|---|---|---|---|---|---|---|---|---|
| 23 | inventory.spec.ts:172 | should batch update the inventory levels | POST | /admin/inventory-items/location-levels/batch | `{update:[{location_id,inventory_item_id,stocked_quantity}]}` | 200 | `{updated:[{location_id,inventory_item_id,stocked_quantity}]}` | Cross-item batch update |
| 24 | inventory.spec.ts:211 | should batch create the inventory levels | POST | /admin/inventory-items/location-levels/batch | `{create:[{location_id,inventory_item_id,stocked_quantity}]}` | 200 | `{created:[{location_id,inventory_item_id,stocked_quantity}]}` | Cross-item batch create |
| 25 | inventory.spec.ts:240 | should batch delete the inventory levels when stocked quantity is 0 and force is false | POST | /admin/inventory-items/location-levels/batch | `{delete:[levelId]}` | 200 | `{deleted:[levelId]}` | Delete with zero stock |
| 26 | inventory.spec.ts:255 | should not delete the inventory levels when stocked quantity is greater than 0 and force is false | POST | /admin/inventory-items/location-levels/batch | `{delete:[levelId]}` | 400 | `{type:"not_allowed",message:"Cannot remove Inventory Levels for :loc because there are stocked items at the locations. Use force flag to delete anyway."}` | Stocked items block delete |
| 27 | inventory.spec.ts:271 | should delete the inventory levels when stocked quantity is greater than 0 and force is true | POST | /admin/inventory-items/location-levels/batch | `{delete:[levelId],force:true}` | 200 | `{deleted:[levelId]}` | Force delete |
| 28 | inventory.spec.ts:286 | should not call listInventoryLevels when update array is empty | POST | /admin/inventory-items/location-levels/batch | `{update:[],create:[],delete:[]}` | 200 | `{created:[],updated:[],deleted:[]}` | Empty arrays |
| 29 | inventory.spec.ts:336 | should delete an inventory location level and create a new one | POST | /admin/inventory-items/:id/location-levels/batch | `{create:[{location_id}],delete:[levelId],force:true}` | 200 | (verified by subsequent GET) | Per-item batch |
| 30 | inventory.spec.ts:357 | should not delete an inventory location level when there is stocked items without force | POST | /admin/inventory-items/:id/location-levels/batch | `{delete:[levelId]}` | 400 | `{type:"not_allowed",message:"Cannot remove Inventory Levels for :loc..."}` | Per-item batch, no force |

Note: #31 (inventory.spec.ts:379 "should successfully add an inventory location") is also per-item batch create, verified by GET.

## Cluster 5: Inventory Export (5 declarations)

| # | Spec line | Declaration | Method | Path | Request body | Status | Response shape | Notes |
|---|---|---|---|---|---|---|---|---|
| 32 | inventory-export.spec.ts:104 | should export a csv file containing the inventory levels per location | POST | /admin/inventory-items/export | `{}` | 202 | `{transaction_id}` then notification with CSV | CSV columns: Item Id, Item Sku, Item Title, Item Stocked Quantity, Item Reserved Quantity, Location [X] Stocked/Reserved/Available Quantity. No Incoming Quantity column. |
| 33 | inventory-export.spec.ts:181 | should export a csv file filtered by specific inventory items | POST | /admin/inventory-items/export?id= | `{}` | 202 | `{transaction_id}` | Filtered by item ID |
| 34 | inventory-export.spec.ts:216 | should include the barcodes of the linked product variant | POST | /admin/inventory-items/export?id= | `{}` | 202 | `{transaction_id}` | CSV includes Variant Barcode, Variant Ean, Variant Upc |
| 35 | inventory-export.spec.ts:285 | should fan out to one row per linked variant | POST | /admin/inventory-items/export?id= | `{}` | 202 | `{transaction_id}` | One row per linked variant with Variant Id, Variant Title, Variant Barcode |
| 36 | inventory-export.spec.ts:386 | should export a csv file filtered by location | POST | /admin/inventory-items/export?location_levels[location_id]= | `{}` | 202 | `{transaction_id}` | Filtered by location |

## Cluster 6: Reservation CRUD (5 declarations)

| # | Spec line | Declaration | Method | Path | Request body | Status | Response shape | Notes |
|---|---|---|---|---|---|---|---|---|
| 37 | reservations.spec.ts:75 | should create a reservation item | POST | /admin/reservations | `{line_item_id,inventory_item_id,location_id,description,quantity}` | 200 | `{reservation:{line_item_id,inventory_item_id,location_id,description,quantity}}` | Basic create |
| 38 | reservations.spec.ts:100 | should throw if available quantity is less than reservation quantity | POST | /admin/reservations?fields=*inventory_item.location_levels | `{quantity:10000,...}` | 400 | `{type:"not_allowed",message:"Not enough stock available for item :id at location :loc"}` | Insufficient stock |
| 39 | reservations.spec.ts:156 | should throw if available quantity is less than reservation quantity (update) | POST | /admin/reservations/:id | `{quantity:100000}` | 400 | `{type:"not_allowed",message:"Not enough stock available..."}` | Update exceeds stock |
| 40 | reservations.spec.ts:169 | should update a reservation item description | POST | /admin/reservations/:id | `{description:"test description 1"}` | 200 | `{reservation:{description}}` | Description update |
| 41 | reservations.spec.ts:186 | should update a reservation item | POST | /admin/reservations/:id | `{quantity:3}` | 200 | `{reservation:{quantity:3}}` | Quantity update |

## Cluster 7: Reservation Delete (1 declaration)

| # | Spec line | Declaration | Method | Path | Request body | Status | Response shape | Notes |
|---|---|---|---|---|---|---|---|---|
| 42 | reservations.spec.ts:231 | should update a reservation item (delete) | DELETE | /admin/reservations/:id | (none) | 200 | `{id,object:"reservation",deleted:true}` | Subsequent GET returns 404 |

## Cluster 8: Reservation List and Filters (16 declarations)

| # | Spec line | Declaration | Method | Path | Query | Status | Response shape | Notes |
|---|---|---|---|---|---|---|---|---|
| 43 | reservations.spec.ts:323 | lists reservation items | GET | /admin/reservations | (none) | 200 | `{reservations:[{id}],count,offset,limit}` | Basic list |
| 44 | reservations.spec.ts:341 | lists reservation items with free text search on SKU | GET | /admin/reservations?q=second | q | 200 | `{reservations:[{id,created_at,description,inventory_item:{full shape},inventory_item_id,line_item_id,location_id,metadata,quantity,updated_at}]}` | Full reservation + inventory_item shape |
| 45 | reservations.spec.ts:384 | lists reservation items with free text search on description | GET | /admin/reservations?q=test | q | 200 | (same as #44) | Search matches description |
| 46 | reservations.spec.ts:427 | lists reservations with inventory_items | GET | /admin/reservations?fields=+inventory_item.* | fields | 200 | `{reservations:[{inventory_item:{id}}]}` | Field selection |
| 47 | reservations.spec.ts:452 | filters by location | GET | /admin/reservations?location_id[] | location_id[] | 200 | `{reservations:[{location_id}]}` | Location filter |
| 48 | reservations.spec.ts:464 | filters by itemID | GET | /admin/reservations?inventory_item_id[] | inventory_item_id[] | 200 | `{reservations:[{inventory_item_id}]}` | Item ID filter |
| 49 | reservations.spec.ts:476 | filters by quantity | GET | /admin/reservations?quantity[$gt]=1 | quantity[$gt] | 200 | `{reservations:[{id}]}` | Numeric comparison |
| 50 | reservations.spec.ts:486 | filters by date | GET | /admin/reservations?created_at[$gte]= | created_at[$gte] | 200 | `{reservations:[{id}]}` | Date comparison |
| 51 | reservations.spec.ts:498 | filters by description using equals | GET | /admin/reservations?description=test description | description | 200 | `{reservations:[{id}]}` | Exact match |
| 52 | reservations.spec.ts:510 | filters by description using equals removes results | GET | /admin/reservations?description=description | description | 200 | `{reservations:[]}` | No match |
| 53 | reservations.spec.ts:519 | filters by description using contains | GET | /admin/reservations?description[$ilike]=%descri% | description[$ilike] | 200 | `{reservations:[{id}]}` | ILIKE contains |
| 54 | reservations.spec.ts:529 | filters by description using starts_with | GET | /admin/reservations?description[$ilike]=test% | description[$ilike] | 200 | `{reservations:[{id}]}` | ILIKE prefix |
| 55 | reservations.spec.ts:538 | filters by description using starts_with removes results | GET | /admin/reservations?description[$ilike]=description% | description[$ilike] | 200 | `{reservations:[]}` | No match |
| 56 | reservations.spec.ts:547 | filters by description using ends_with | GET | /admin/reservations?description[$ilike]=%test | description[$ilike] | 200 | `{reservations:[]}` | No match |
| 57 | reservations.spec.ts:556 | filters by description using ends_with removes results | GET | /admin/reservations?description[$ilike]=%description | description[$ilike] | 200 | `{reservations:[{id}]}` | ILIKE suffix |

## Non-HTTP Declarations (3)

| # | Spec line | Declaration | Type | Notes |
|---|---|---|---|---|
| 58 | inventory.spec.ts:1136 | updateInventoryItemsWorkflow - should not call listInventoryItems when updates is empty | Workflow | Internal service optimization, no HTTP |
| 59 | reservations.spec.ts:569 | updateReservationsWorkflow - should not call listReservations when data is empty | Workflow | Internal service optimization, no HTTP |
| 60 | reservations.spec.ts:587-660 | reserved_quantity consistency after soft-delete and restore (2 tests) | Service | Direct service calls: softDeleteReservationItems/restoreReservationItems |

---

## Response Shape Notes

### Inventory Item Shape
```json
{
  "id": "inv_...",
  "sku": "string|null",
  "title": "string|null",
  "description": "string|null",
  "origin_country": "string|null",
  "hs_code": "string|null",
  "mid_code": "string|null",
  "material": "string|null",
  "weight": "number|null",
  "length": "number|null",
  "height": "number|null",
  "width": "number|null",
  "requires_shipping": true,
  "unit_of_measure": "string|null",
  "thumbnail": "string|null",
  "metadata": "null",
  "stocked_quantity": "number (sum across levels)",
  "reserved_quantity": "number (sum across levels)",
  "location_levels": ["array of InventoryLevel or absent"],
  "created_at": "ISO string",
  "updated_at": "ISO string"
}
```

### Inventory Level Shape
```json
{
  "id": "ilev_...",
  "inventory_item_id": "inv_...",
  "location_id": "sloc_...",
  "stocked_quantity": "number >= 0",
  "reserved_quantity": "number >= 0",
  "incoming_quantity": "number >= 0",
  "available_quantity": "computed: stocked - reserved",
  "metadata": "null"
}
```

### Reservation Shape
```json
{
  "id": "res_...",
  "line_item_id": "string",
  "inventory_item_id": "inv_...",
  "location_id": "sloc_...",
  "description": "string|null",
  "quantity": "number > 0",
  "metadata": "null",
  "inventory_item": "InventoryItem (when expanded via fields)",
  "created_at": "ISO string",
  "updated_at": "ISO string"
}
```

### Batch Level Response
```json
{
  "created": ["InventoryLevel[]"],
  "updated": ["InventoryLevel[]"],
  "deleted": ["string[] (level IDs)"]
}
```

### Delete Responses
- Inventory item: `{id, object:"inventory_item", deleted:true}`
- Inventory level: `{id, object:"inventory-level", deleted:true, parent: InventoryItem}`
- Reservation: `{id, object:"reservation", deleted:true}`

### Export Response
- Status 202: `{transaction_id: "string"}`
- Completion signaled by notification with title "Inventory export", file URL pointing to CSV
- CSV columns: Item Id, Item Sku, Item Title, Item Stocked Quantity, Item Reserved Quantity, per-location Stocked/Reserved/Available, optionally Variant Id/Title/Barcode/Ean/Upc

### Error Types
- `not_found` (404): missing item, level, or location
- `not_allowed` (400): insufficient stock, reservations block delete, stocked items block level delete
- `invalid_data` (400): validation (negative quantities)

### Route Handler Files
- `/tmp/medusa-ref/packages/medusa/src/api/admin/inventory-items/route.ts` - POST (create), GET (list)
- `/tmp/medusa-ref/packages/medusa/src/api/admin/inventory-items/[id]/route.ts` - GET, POST (update), DELETE
- `/tmp/medusa-ref/packages/medusa/src/api/admin/inventory-items/[id]/location-levels/route.ts` - POST (create level), GET (list levels)
- `/tmp/medusa-ref/packages/medusa/src/api/admin/inventory-items/[id]/location-levels/[location_id]/route.ts` - DELETE, POST (update level)
- `/tmp/medusa-ref/packages/medusa/src/api/admin/inventory-items/[id]/location-levels/batch/route.ts` - POST (per-item batch)
- `/tmp/medusa-ref/packages/medusa/src/api/admin/inventory-items/location-levels/batch/route.ts` - POST (cross-item batch)
- `/tmp/medusa-ref/packages/medusa/src/api/admin/inventory-items/export/route.ts` - POST (export)
- `/tmp/medusa-ref/packages/medusa/src/api/admin/reservations/route.ts` - GET (list), POST (create)
- `/tmp/medusa-ref/packages/medusa/src/api/admin/reservations/[id]/route.ts` - GET, POST (update), DELETE
