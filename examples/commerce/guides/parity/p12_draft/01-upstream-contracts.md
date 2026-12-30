# p12 Draft Orders - Upstream Contract Ledger

Source specs (Medusa 2.25.6, pinned):
- `integration-tests/http/__tests__/draft-order/admin/draft-order.spec.ts`
- `integration-tests/http/__tests__/draft-order/admin/draft-order-calculated-shipping.spec.ts`

Route handlers: `packages/medusa/src/api/admin/draft-orders/`

## Declaration count

| Spec file | Declarations |
|---|---:|
| draft-order.spec.ts | 31 |
| draft-order-calculated-shipping.spec.ts | 8 |
| **Total** | **39** |

## Cluster A: Draft order CRUD (7 declarations)

| # | Spec line | Declaration | Method & path | Request body | Response | Status |
|---|---|---|---|---|---|---|
| 1 | draft-order.spec.ts:181 | should get a list of draft orders | GET /admin/draft-orders | (none) | `{ draft_orders: [{ email, ... }], count, offset, limit }` | 200 |
| 2 | draft-order.spec.ts:198 | should create a draft order | POST /admin/draft-orders | `{ email, region_id }` | `{ draft_order: { email, region_id, ... } }` | 200 |
| 3 | draft-order.spec.ts:213 | should create a draft order without an email or customer_id | POST /admin/draft-orders | `{ region_id }` | `{ draft_order: { email: falsy, customer_id: falsy, region_id } }` | 200 |
| 4 | draft-order.spec.ts:231 | should get a draft order | GET /admin/draft-orders/:id | (none) | `{ draft_order: { email, region_id, ... } }` | 200 |
| 5 | draft-order.spec.ts:244 | should update a draft order | POST /admin/draft-orders/:id | `{ email }` | `{ draft_order: { email: updated } }` | 200 |
| 6 | draft-order.spec.ts:256 | should use the secret key linked user to set created_by | POST /admin/draft-orders/:id (Basic auth) then GET /admin/orders/:id/changes | `{ email }` | `{ draft_order: { email } }` and `{ order_changes: [{ created_by: userId }] }` | 200 |
| 7 | draft-order.spec.ts:301 | should delete a draft order | DELETE /admin/draft-orders/:id | (none) | `{ id, object: "draft-order", deleted: true }` | 200 |

Route handler contracts:
- **GET /admin/draft-orders** (`route.ts` GET): Filters by `is_draft_order: true`, returns `{ draft_orders, count, offset, limit }` via `getOrdersListWorkflow`.
- **POST /admin/draft-orders** (`route.ts` POST): Accepts `AdminCreateDraftOrder & AdditionalData`. Resolves currency from region if absent, email from customer if absent. Normalizes string addresses to `_id` fields. Sets `status: DRAFT`, `is_draft_order: true`. Returns `{ draft_order }`.
- **GET /admin/draft-orders/:id** (`[id]/route.ts` GET): Accepts `version` query param. Returns `{ draft_order }`.
- **POST /admin/draft-orders/:id** (`[id]/route.ts` POST): Accepts `AdminUpdateDraftOrder`. Uses `secret_key_context.created_by ?? auth_context.actor_id`. Returns `{ draft_order }`.
- **DELETE /admin/draft-orders/:id** (`[id]/route.ts` DELETE): Returns `{ id, object: "draft-order", deleted: true }`.

## Cluster B: Draft order edit lifecycle (5 declarations)

| # | Spec line | Declaration | Method & path | Request body | Response | Status |
|---|---|---|---|---|---|---|
| 8 | draft-order.spec.ts:319 | should not treat the pending transfer as a draft order edit | POST edit/items, POST edit/confirm | `{ items: [] }`, `{}` | Error responses | 400, 400 |
| 9 | draft-order.spec.ts:861 | should not create reservations on draft order edit confirmation | POST edit, POST edit/items (x3), POST edit/confirm, POST edit, POST edit/items, POST edit/items/item/:id (remove), POST edit/items/item/:id (update), POST edit/confirm, GET /admin/reservations | variant_id + quantity | `{ draft_order_preview }`, reservations remain empty | 200 |
| 10 | draft-order.spec.ts:973 | should update item metadata | POST edit, POST edit/items (with metadata), POST edit/confirm, POST edit, POST edit/items/item/:id (with metadata + quantity), POST edit/confirm, GET | `{ variant_id, quantity, metadata }` | `{ draft_order_preview: { items: [{ metadata: merged }] } }` | 200 |
| 11 | draft-order.spec.ts:2310 | should apply price from price list associated to a customer group when customer rules match | POST edit, POST edit/items | `{ variant_id, quantity }` | `{ draft_order_preview: { items: [{ unit_price: 2, compare_at_unit_price: 10 }] } }` | 200 |
| 12 | draft-order.spec.ts:2345 | should apply price from price list associated to a customer group when items are provided at draft order creation | POST /admin/draft-orders (with items), GET | `{ customer_id, region_id, items: [{ variant_id, quantity }] }` | `{ draft_order: { items: [{ unit_price: 2 }] } }` | 200 |

Route handler contracts:
- **POST /admin/draft-orders/:id/edit** (`edit/route.ts` POST): Begins edit via `beginDraftOrderEditWorkflow`. Returns `{ draft_order_preview }`.
- **DELETE /admin/draft-orders/:id/edit** (`edit/route.ts` DELETE): Cancels edit via `cancelDraftOrderEditWorkflow`. Returns `{ id, object: "draft-order-edit", deleted: true }`.
- **POST /admin/draft-orders/:id/edit/confirm** (`edit/confirm/route.ts` POST): Confirms via `confirmDraftOrderEditWorkflow`. Returns `{ draft_order_preview }`.
- **POST /admin/draft-orders/:id/edit/request** (`edit/request/route.ts` POST): Requests via `requestDraftOrderEditWorkflow`. Returns `{ draft_order_preview }`.

## Cluster C: Draft order edit items (5 declarations)

| # | Spec line | Declaration | Method & path | Request body | Response | Status |
|---|---|---|---|---|---|---|
| 13 | draft-order.spec.ts:2448 | should not allow adding an out-of-stock variant without allow_backorder | POST edit/items | `{ items: [{ variant_id, quantity: 1 }] }` | Error: "does not have the required inventory" | 400 |
| 14 | draft-order.spec.ts:2465 | should allow adding an out-of-stock variant when allow_backorder is true | POST edit/items | `{ items: [{ variant_id, quantity: 1, allow_backorder: true }] }` | `{ draft_order_preview: { items: [{ variant_id, quantity }] } }` | 200 |
| 15 | draft-order.spec.ts:2489 | should convert a draft order with an out-of-stock item added with allow_backorder | POST edit/items, POST edit/confirm, POST convert-to-order, GET /admin/reservations | `{ items: [{ variant_id, quantity: 2, allow_backorder: true }] }` | `{ order: { status: "pending" } }`, reservations include the backordered item | 200 |

Route handler contracts:
- **POST /admin/draft-orders/:id/edit/items** (`edit/items/route.ts` POST): Accepts `AdminAddDraftOrderItemsType` with `items` array. Each item: `{ variant_id, quantity, unit_price?, metadata?, allow_backorder?, title? }`. Returns `{ draft_order_preview }`.
- **POST /admin/draft-orders/:id/edit/items/item/:item_id** (`edit/items/item/[item_id]/route.ts` POST): Accepts `AdminUpdateDraftOrderItemType` with `{ quantity, unit_price?, metadata? }`. Returns `{ draft_order_preview }`.
- **POST /admin/draft-orders/:id/edit/items/:action_id** (`edit/items/[action_id]/route.ts` POST): Updates pending action. Accepts `AdminUpdateDraftOrderActionItem`. Returns `{ draft_order_preview }`.
- **DELETE /admin/draft-orders/:id/edit/items/:action_id** (`edit/items/[action_id]/route.ts` DELETE): Removes pending action. Returns `{ draft_order_preview }`.

## Cluster D: Draft order conversion to order (5 declarations)

| # | Spec line | Declaration | Method & path | Request body | Response | Status |
|---|---|---|---|---|---|---|
| 16 | draft-order.spec.ts:461 | should convert a draft order to an order | POST convert-to-order | `{}` | `{ order: { status: "pending" } }` | 200 |
| 17 | draft-order.spec.ts:472 | should recompute tax lines when the shipping address changes and carry the current jurisdiction's tax into the converted order | POST edit, POST edit/items, POST edit/confirm, GET (with tax fields), POST update (shipping_address), GET, POST convert-to-order, GET order (with tax fields) | `{ shipping_address: { province: "CA" } }` | tax_lines rate changes from 2 to 5, tax_total from 0.2 to 0.5, carried into converted order | 200 |
| 18 | draft-order.spec.ts:562 | should create reservations on draft order to order conversion | POST edit, POST edit/items (x2), GET /admin/reservations, POST edit/confirm, POST convert-to-order, GET /admin/reservations | variant items | reservations empty before confirm, populated after convert with correct inventory_item_id and quantity | 200 |
| 19 | draft-order.spec.ts:639 | should convert a draft order with a custom item (without variant_id) to an order | POST edit, POST edit/items, POST edit/confirm, POST convert-to-order | `{ items: [{ title: "Custom Item", quantity: 2, unit_price: 1500 }] }` | `{ order: { status: "pending" } }` | 200 |
| 20 | draft-order.spec.ts:676 | should convert a draft order with both variant items and custom items to an order | POST edit, POST edit/items, POST edit/confirm, POST convert-to-order, GET /admin/reservations | `{ items: [{ variant_id, quantity: 1 }, { title: "Custom Item", quantity: 1, unit_price: 2000 }] }` | reservations for variant item only, `{ order: { status: "pending" } }` | 200 |

Route handler contract:
- **POST /admin/draft-orders/:id/convert-to-order** (`[id]/convert-to-order/route.ts` POST): Runs `convertDraftOrderWorkflow`. Returns `{ order }` with the converted order's fields.

## Cluster E: Draft order promotions (7 declarations)

| # | Spec line | Declaration | Method & path | Request body | Response | Status |
|---|---|---|---|---|---|---|
| 21 | draft-order.spec.ts:1133 | should recompute adjustments when adding items after promotions | POST edit, POST edit/items, POST edit/promotions, POST edit/items | `{ promo_codes: [code] }`, then `{ items: [{ variant_id, quantity }] }` | discount_total: 200, each item has adjustment with code, amount: 100, promotion_id | 200 |
| 22 | draft-order.spec.ts:1270 | should apply and remove shipping method adjustments for a shipping promotion | POST edit, POST edit/items, POST edit/shipping-methods, POST edit/promotions, POST edit/confirm, GET, POST edit, DELETE edit/promotions, POST edit/confirm, GET | `{ promo_codes: ["FREE-SHIPPING"] }` | shipping_methods[0].adjustments with code, amount: 5; after removal: promotions empty, shipping_discount_total: 0 | 200 |
| 23 | draft-order.spec.ts:1385 | should apply an eligible automatic item promotion when items are added and updated without a linked promotion | POST edit, POST edit/items, POST edit/confirm, POST edit, POST edit/items/item/:id, POST edit/confirm, GET | `{ quantity: 2 }` | adjustments with amount: 200 after update, discount_total: 200 on final GET | 200 |
| 24 | draft-order.spec.ts:1487 | should apply an eligible automatic shipping promotion when a shipping method is added without a linked promotion | POST edit, POST edit/items, POST edit/shipping-methods | `{ shipping_option_id }` | shipping_methods[0].adjustments with code, amount: 5 | 200 |
| 25 | draft-order.spec.ts:1580 | should keep a promotion already linked to the draft order when it is re-added and the edit is cancelled | POST edit, POST edit/promotions, DELETE edit, GET | `{ promo_codes: [code] }` | promotions still contains the code after cancel | 200 |
| 26 | draft-order.spec.ts:1608 | should not return null promotions when a linked promotion is deleted | DELETE /admin/promotions/:id, GET | (none) | promotions: [] (not null) | 200 |
| 27 | draft-order.spec.ts:1721 | should apply the promotion only to items matching the product tag rule | POST edit, POST edit/items, POST edit/confirm, POST edit, POST edit/promotions, POST edit/confirm, GET | `{ promo_codes: ["TAG_ONLY_PROMO"] }` | tagged item: adjustments with code, discount_total: 5.1; untagged item: no adjustments, discount_total: 0 | 200 |

Route handler contracts:
- **POST /admin/draft-orders/:id/edit/promotions** (`edit/promotions/route.ts` POST): Accepts `{ promo_codes: string[] }`. Runs `addDraftOrderPromotionWorkflow`. Returns `{ draft_order_preview }`.
- **DELETE /admin/draft-orders/:id/edit/promotions** (`edit/promotions/route.ts` DELETE): Accepts `{ promo_codes: string[] }`. Runs `removeDraftOrderPromotionsWorkflow`. Returns `{ draft_order_preview }`.

## Cluster F: Draft order shipping methods (7 declarations)

| # | Spec line | Declaration | Method & path | Request body | Response | Status |
|---|---|---|---|---|---|---|
| 28 | draft-order.spec.ts:1921 | should delete a shipping method from the draft order | POST edit, DELETE edit/shipping-methods/method/:id, POST edit/confirm, GET | (none) | preview.shipping_methods.length: 0, confirmed order.shipping_methods.length: 0 | 200 |
| 29 | draft-order.spec.ts:1956 | should ensure that the shipping method is removed from the order and tax lines are updated with multiple shipping methods | POST edit, POST edit/shipping-methods (heavy), POST edit/confirm, POST edit, DELETE edit/shipping-methods/method/:id, POST edit/confirm, GET | (none) | Before removal: total 25.5, subtotal 25, tax_total 0.5 with two shipping methods. After: total 15.3, subtotal 15, tax_total 0.3 with one | 200 |
| 30 | draft-order.spec.ts:2102 | should mark an existing shipping method as custom amount when updated with a custom_amount | POST edit, POST edit/shipping-methods/method/:id, POST edit/confirm, GET | `{ custom_amount: 15 }` | shipping_methods: [{ amount: 15, is_custom_amount: true }] | 200 |
| 31 | draft-order.spec.ts:2141 | should save metadata and description when adding a shipping method | POST edit, POST edit/shipping-methods, POST edit/confirm, GET | `{ shipping_option_id, description: "Leave at the door", metadata: { delivery_option: "pickup" } }` | shipping_methods: [{ description, metadata }] | 200 |

Route handler contracts:
- **POST /admin/draft-orders/:id/edit/shipping-methods** (`edit/shipping-methods/route.ts` POST): Accepts `AdminAddDraftOrderShippingMethodType` with `{ shipping_option_id, custom_amount?, description?, metadata? }`. Returns `{ draft_order_preview }`.
- **POST /admin/draft-orders/:id/edit/shipping-methods/method/:method_id** (`edit/shipping-methods/method/[method_id]/route.ts` POST): Accepts `AdminUpdateDraftOrderShippingMethodType` with `{ custom_amount?, description?, metadata? }`. Returns `{ draft_order_preview }`.
- **DELETE /admin/draft-orders/:id/edit/shipping-methods/method/:method_id** (`edit/shipping-methods/method/[method_id]/route.ts` DELETE): Removes committed shipping method. Returns `{ draft_order_preview }`.
- **POST /admin/draft-orders/:id/edit/shipping-methods/:action_id** (`edit/shipping-methods/[action_id]/route.ts` POST): Updates pending shipping action. Returns `{ draft_order_preview }`.
- **DELETE /admin/draft-orders/:id/edit/shipping-methods/:action_id** (`edit/shipping-methods/[action_id]/route.ts` DELETE): Removes pending shipping action. Returns `{ draft_order_preview }`.

## Cluster G: Calculated shipping (8 declarations)

| # | Spec line | Declaration | Method & path | Request body | Response | Status |
|---|---|---|---|---|---|---|
| 32 | calc-shipping.spec.ts:247 | adds a calculated shipping option using the provider-calculated price | POST edit, POST edit/items (qty 2), POST edit/shipping-methods, POST edit/confirm, GET | `{ shipping_option_id: calculatedId }` | shipping_methods: [{ shipping_option_id, amount: 3.0 (2*1.5), is_custom_amount: false }] | 200 |
| 33 | calc-shipping.spec.ts:267 | uses the custom amount when one is provided for a calculated option | POST edit, POST edit/items (qty 2), POST edit/shipping-methods (custom_amount: 99), POST edit/confirm, GET | `{ shipping_option_id, custom_amount: 99 }` | shipping_methods: [{ amount: 99, is_custom_amount: true }] | 200 |
| 34 | calc-shipping.spec.ts:283 | adds a flat-rate shipping option | POST edit, POST edit/items (qty 2), POST edit/shipping-methods, POST edit/confirm, GET | `{ shipping_option_id: flatId }` | shipping_methods: [{ shipping_option_id, amount: 5 }] | 200 |
| 35 | calc-shipping.spec.ts:298 | refreshes the calculated shipping price when items are added | POST edit, POST edit/items (qty 2), POST edit/shipping-methods, POST edit/items (qty 3), POST edit/confirm, GET | add items after shipping | shipping_methods: [{ amount: 7.5 (5*1.5), is_custom_amount: false }] | 200 |
| 36 | calc-shipping.spec.ts:318 | recalculates the calculated price when a custom amount is reset to null | POST edit, POST edit/items (qty 2), POST edit/shipping-methods (custom_amount: 99), POST edit/shipping-methods/:action_id | `{ shipping_option_id, custom_amount: null }` | shipping_methods: [{ amount: 3.0, is_custom_amount: false }] | 200 |
| 37 | calc-shipping.spec.ts:354 | refreshes an already-applied calculated method when a later edit changes items | POST edit, POST edit/items (qty 2), POST edit/shipping-methods, POST edit/confirm, POST edit, POST edit/items (qty 3), POST edit/confirm, GET | add items in second edit | shipping_methods: [{ amount: 7.5, is_custom_amount: false }] | 200 |
| 38 | calc-shipping.spec.ts:380 | refreshes the pending shipping method amount in the preview before confirm | POST edit, POST edit/items (qty 2), POST edit/shipping-methods, POST edit/items (qty 3) | add items in same edit | preview.shipping_methods[0].amount: 7.5 before confirm | 200 |
| 39 | calc-shipping.spec.ts:399 | prices a calculated method using only items in its shipping profile | POST edit, POST edit/items (qty 2, default profile), POST edit/items (qty 4, profile B), POST edit/shipping-methods | mixed profiles | method.amount: 3.0 (only 2 default-profile items count) | 200 |

## Response-shape notes

1. **List response**: `{ draft_orders: AdminOrder[], count, offset, limit }` -- standard paginated envelope.
2. **Single response**: `{ draft_order: AdminDraftOrder }` -- wraps the order with draft-specific fields.
3. **Preview response**: `{ draft_order_preview: AdminDraftOrderPreview }` -- returned by all edit sub-routes. Contains `items`, `shipping_methods`, `discount_total`, `item_discount_total`, `shipping_discount_total`, `subtotal`, `tax_total`, `total`, and per-item/per-shipping `adjustments`.
4. **Delete response**: `{ id, object: "draft-order", deleted: true }`.
5. **Convert response**: `{ order: AdminOrder }` -- the converted order with `status: "pending"`.
6. **Edit cancel response**: `{ id, object: "draft-order-edit", deleted: true }`.
7. **Amounts**: Medusa uses major units (decimal dollars) in draft order responses. The native example uses minor units for prices but major units for draft order totals in the comparison fixtures.
8. **Tax fields**: Accessed via `?fields=+tax_total,+items.tax_total,+items.tax_lines.rate`. Tax lines contain `{ rate }`.
9. **Promotion adjustments**: Per-item `{ code, amount, promotion_id }` in `adjustments` array. Per-shipping same shape.
10. **Shipping method fields**: `shipping_option_id`, `amount`, `is_custom_amount`, `subtotal`, `total`, `tax_total`, `description`, `metadata`, `actions`.
11. **Custom items**: Items without `variant_id` use `{ title, quantity, unit_price }`.
12. **Backorder**: `allow_backorder: true` on an item bypasses inventory availability checks.
13. **Price list integration**: When a customer belongs to a group with a price list, `unit_price` reflects the price list amount and `compare_at_unit_price` reflects the original.
14. **Calculated shipping**: `price_type: "calculated"` options invoke the provider's `calculatePrice`. The amount refreshes when items change in the same edit or across confirmed edits. `custom_amount` overrides the calculated value; resetting to `null` restores the provider calculation. `is_custom_amount` tracks which mode is active.
15. **Secret key context**: `POST /admin/draft-orders/:id` uses `secret_key_context.created_by` when authenticated via a secret API key, setting `created_by` on the resulting order change.
