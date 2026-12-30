# p11 Upstream Contracts — Returns, Claims, Exchanges, Refunds, Order Edits, Order Changes

Source: Medusa 2.25.6 integration-tests/http/__tests__ (pinned commit 099ee0fc).
94 declarations across 12 spec files.

## 1. Returns Lifecycle (returns/returns.spec.ts — 14 declarations)

| # | Declaration | HTTP Method & Path | Request Body | Asserted Response | Status |
|---|---|---|---|---|---|
| 1 | Full flow with 2 orders | POST /admin/returns; POST /admin/returns/:id/request-items; POST /admin/returns/:id/shipping-method; POST /admin/returns/:id/request-items/:id; POST /admin/returns/:id/request; GET /admin/returns | `{order_id, description}`; `{items:[{id,quantity}]}`; `{shipping_option_id}`; `{quantity}`; `{}` | return.created_by is string; GET returns array of length 2 | 200 |
| 2 | should initiate a return | POST /admin/returns; POST /admin/returns/:id; POST /admin/returns/:id/request-items; DELETE /admin/returns/:id/request-items/:id; POST /admin/returns/:id/request-items; POST /admin/returns/:id/request-items/:id; POST /admin/returns/:id/shipping-method; DELETE /admin/returns/:id/shipping-method/:id; POST /admin/returns/:id/shipping-method; POST /admin/returns/:id/shipping-method/:id; POST /admin/returns/:id/request; GET /admin/returns/:id; GET /admin/orders/:id/preview | `{order_id,description}`; `{location_id,metadata,no_notification}`; `{items:[{id,quantity,reason_id}]}`; `{quantity, internal_note, reason_id}`; `{shipping_option_id}`; `{custom_amount, internal_note}`; `{}` | return.status="open"; order_change.change_type="return_request"; preview summary fields (transaction_total, current_order_total, pending_difference, paid_total, refunded_total); item detail fields (return_requested_quantity); shipping_methods amounts; return.status="requested"; return.items[].reason; fulfillment created with requires_shipping=true | 200 |
| 3 | should cancel a return request | POST /admin/returns; POST /admin/returns/:id/request-items; POST /admin/returns/:id/shipping-method; DELETE /admin/returns/:id/request | `{order_id,description}`; `{items:[{id,quantity,reason_id}]}`; `{shipping_option_id}`; — | After cancel, re-request returns 404 "Return id not found"; shipping methods cleared | 200, 404 |
| 4 | should receive the return | POST /admin/returns/:id/receive; POST /admin/returns/:id/receive-items; POST /admin/returns/:id/receive-items/:id (invalid qty=0); POST /admin/returns/:id/dismiss-items; POST /admin/returns/:id/receive/confirm | `{internal_note}`; `{items:[{id,quantity}]}`; `{quantity:0}`; `{items:[{id,quantity}]}`; `{}` | order_change.change_type="return_receive"; preview detail (return_requested_quantity, return_received_quantity, return_dismissed_quantity, written_off_quantity); receive-items qty=0 returns error; return.items[].received_quantity=2, damaged_quantity=1; inventory stocked_quantity restored to 1 | 200, error |
| 5 | should receive the return in multiple batches | POST /admin/returns/:id/receive; POST /admin/returns/:id/receive-items; POST /admin/returns/:id/receive/confirm (x2 batches) | `{items:[{id,quantity:1}]}` per batch | First batch: status="partially_received", received_quantity=1; Second batch: status="received", received_quantity=2; stocked_quantity=2 | 200 |
| 6 | should accumulate damage quantity across batches (it.each x2) | POST /admin/returns/:id/receive; POST /admin/returns/:id/dismiss-items or receive-items; POST /admin/returns/:id/receive/confirm | varies by case | damaged=1 stocked=1 ("damaged then received"); damaged=2 stocked=0 ("damaged in both batches") | 200 |
| 7 | should confirm return request (block 1) | POST /admin/returns/:id/request-items; POST /admin/returns/:id/request | `{items:[{id,quantity,reason_id,internal_note}]}`; `{}` | return.status="requested", requested_at is string | 200 |
| 8 | should confirm return request with shipping (block 1) | POST /admin/returns/:id/request-items; POST /admin/returns/:id/shipping-method; POST /admin/returns/:id/request | items + `{shipping_option_id}` + `{}` | preview.shipping_methods contain Return shipping amount=1000; return.status="requested" | 200 |
| 9 | should confirm return request (block 2, duplicate) | same as #7 | same | same | 200 |
| 10 | should confirm return request with shipping (block 2, duplicate) | same as #8 | same | same | 200 |
| 11 | gets a return reason | GET /admin/return-reasons/:id | — | keys: id, created_at, updated_at, value, description, label; value="return-reason-test" | 200 |
| 12 | updates a return reason | POST /admin/return-reasons/:id | `{value, label}` | value="new-return-reason", label="New return reason", description preserved | 200 |
| 13 | deletes a return reason | DELETE /admin/return-reasons/:id | — | `{id, object:"return_reason", deleted:true}` | 200 |
| 14 | should request a return (Store) | POST /store/returns | `{order_id, items:[{id,quantity,reason_id}...], return_shipping:{option_id}}` | return.status="requested", requested_at > 0; items[].item_id, reason_id; shipping_methods[].shipping_option_id | 200 |

## 2. Return Translations (returns/return-translation.spec.ts — 5 declarations)

| # | Declaration | HTTP Method & Path | Asserted Behavior |
|---|---|---|---|
| 15 | translate return shipping method name using French locale | POST /admin/returns/:id/shipping-method → preview | shipping_method.name="Expédition de retour" when order locale=fr-FR |
| 16 | use original shipping method name when order has no locale | same | shipping_method.name="Return shipping" when no locale |
| 17 | use original name when locale has no translation | same | shipping_method.name="Return shipping" when locale=en-US (no translation) |
| 18 | translate return shipping method with custom price | POST /admin/returns/:id/shipping-method with `{custom_amount:500}` | name translated, amount=500 |
| 19 | keep translation after confirming return request | GET /admin/orders/:id after request | shipping_method.name="Expédition de retour" persists on confirmed order |

## 3. Return Tax Line Translations (returns/returns-translations.spec.ts — 2 declarations)

| # | Declaration | HTTP Method & Path | Asserted Behavior |
|---|---|---|---|
| 20 | translate shipping method tax lines based on order locale | POST /admin/returns lifecycle → GET /admin/orders/:id | tax_line.description="Taux par défaut CA" for fr-FR order |
| 21 | use original tax line description when order has no locale | same | tax_line.description="CA Default Rate" |

## 4. Claims Lifecycle (claims/claims.spec.ts — 13 declarations)

| # | Declaration | HTTP Method & Path | Request Body | Asserted Response |
|---|---|---|---|---|
| 22 | should verify order summary at each level | GET /admin/orders/:id | — | summary: paid_total=61, refunded_total=0, transaction_total=61, pending_difference=0, current_order_total=61, original_order_total=61 |
| 23 | should complete flow with fulfilled items successfully (inbound+outbound) | GET /admin/orders/:id; POST /admin/orders/:id/fulfillments | `{items:[{id,quantity}]}`; `{location_id,items}` | payment_collections[0].status="not_paid", amount=113.21; fulfillment succeeds |
| 24 | should go through cancel flow successfully | POST /admin/fulfillments/:id/cancel; POST /admin/claims/:id/cancel; GET /admin/claims/:id | — | claim.canceled_at defined; reservations cleared |
| 25 | should create a payment collection successfully & mark as paid | POST /admin/payment-collections; DELETE /admin/payment-collections/:id; POST /admin/payment-collections/:id/mark-as-paid | `{order_id, amount:100}`; —; `{order_id}` | created: status="not_paid"; deleted: `{id, object:"payment-collection", deleted:true}`; marked: status="completed", authorized_amount=captured_amount=113.21 |
| 26 | should complete flow with fulfilled items successfully (outbound only) | POST /admin/claims/:id/request; GET /admin/claims/:id; POST /admin/orders/:id/fulfillments; POST /admin/orders/:id/fulfillments/:id/shipments | — | claim.additional_items=1, claim_items=1, canceled_at=null; fulfillment_status transitions: partially_fulfilled → fulfilled → partially_shipped → shipped |
| 27 | should remove outbound shipping method when outbound items completely removed | DELETE /admin/exchanges/:id/outbound/items/:id (via claim outbound) | — | After removing all outbound items, preview shows 0 outbound items and 0 outbound shipping methods |
| 28 | test inbound only | POST /admin/claims/:id/claim-items; POST /admin/claims/:id/request; GET /admin/claims | `{items:[{id,reason,quantity}]}`; `{}` | claims.length=1, additional_items=0, claim_items=1; summary: pending_difference=-9.7, current_order_total=76.3 |
| 29 | should remove inbound shipping method when inbound items completely removed | DELETE /admin/claims/:id/inbound/items/:id | — | After removing all inbound items, preview shows 0 return items and 0 return shipping methods |
| 30 | carry_over_promotions flag disabled before request | POST /admin/claims; POST .../inbound/items; POST .../outbound/items; POST /admin/order-changes/:id `{carry_over_promotions:true}`; POST .../request; GET /admin/orders/:id | varies | With flag=true: outbound item gets adjustments (amount=1.2); with flag=false: no adjustments; after request with flag=false: no adjustments on final order |
| 31 | carry_over_promotions flag enabled before request | same routes | same | With flag=true before request: outbound item keeps adjustments (amount=1.2) on final order |
| 32 | should get an existing claim for given id | GET /admin/claims/:id; GET /admin/claims/invalid-id | — | 200: claim.id matches; 404: "Claim with id: invalid-claim-id was not found" |
| 33 | should get claim keys | GET /admin/claims/:id | — | keys: id, created_at, updated_at, canceled_at, type, order_id, return_id, display_id, order_version, refund_amount, additional_items, claim_items |
| 34 | should get claim with claim items | GET /admin/claims/:id?fields=id,*claim_items; GET /admin/orders/:id/line-items | — | claim_items[].item_id, reason=PRODUCTION_FAILURE; additional_items undefined; line items with version and history |

## 5. Claims Translations (claims/claims-translations.spec.ts — 11 declarations)

| # | Declaration | Asserted Behavior |
|---|---|---|
| 35 | translate tax lines when adding outbound items (fr-FR) | newItem.tax_lines[].description="Taux par défaut CA" |
| 36 | use original tax line description when no locale (outbound items) | description="CA Default Rate" |
| 37 | translate shipping method tax lines (outbound shipping, fr-FR) | outbound shipping tax_line.description="Taux par défaut CA" |
| 38 | use original tax line description when no locale (outbound shipping) | description="CA Default Rate" |
| 39 | preserve tax line translations when updating item quantity | After quantity update, tax_line.description="Taux par défaut CA" |
| 40 | translate inbound shipping method name (fr-FR) | inbound.name="Expédition de retour" |
| 41 | use original inbound shipping method name when no locale | inbound.name="Return shipping" |
| 42 | translate outbound shipping method (fr-FR) | outbound.name="Expédition sortante" |
| 43 | use original outbound shipping method name when no locale | outbound.name="Outbound shipping" |
| 44 | translate both inbound and outbound shipping methods | inbound="Expédition de retour", outbound="Expédition sortante" |
| 45 | keep translations after confirming claim request | outbound.name="Expédition sortante" on confirmed order |

## 6. Exchanges Lifecycle (exchanges/exchanges.spec.ts — 8 declarations)

| # | Declaration | HTTP Method & Path | Asserted Response |
|---|---|---|---|
| 46 | test full exchange flow | POST /admin/exchanges; POST .../inbound/items; POST .../outbound/items; POST .../request; POST /admin/returns/:id/receive; POST .../receive-items; POST .../receive/confirm | exchange.created_by is string; orderBefore.total=61, after exchange total=112; after receive total=62 (+tax of new item) |
| 47 | should fail to add inbound shipping when option has no price | POST /admin/exchanges/:id/inbound/shipping-method (no price); POST with `{custom_amount:5}` | 400: "Shipping option X does not have a price for this order"; custom_amount override succeeds with amount=5 |
| 48 | Full flow with 2 orders | POST /admin/exchanges (x2); POST .../inbound/items; POST .../inbound/shipping-method; POST .../request; POST .../outbound/items; POST .../request; GET /admin/exchanges; POST /admin/fulfillments/:id/cancel; POST /admin/exchanges/:id/cancel | Exchange requires both inbound and outbound (400 without); exchanges.length=2; additional_items=1; canceled_at defined after cancel |
| 49 | should remove outbound shipping when outbound items removed | DELETE /admin/exchanges/:id/outbound/items/:id | 0 exchange items, 0 exchange shipping methods in preview |
| 50 | should remove inbound shipping when inbound items removed | DELETE /admin/exchanges/:id/inbound/items/:id | 0 return items, 0 return shipping methods in preview |
| 51 | should update adjustments when adding inbound and outbound item | POST /admin/exchanges; POST .../outbound/items; POST .../inbound/items; POST .../request; POST /admin/returns/:id/receive; POST .../receive-items; POST .../receive/confirm | With carry_over_promotions: original total=23.24, total=20.916; after receive confirm: total=11.016, original_total=12.24 |
| 52 | carry_over_promotions flag disabled before request (exchange) | POST /admin/order-changes/:id toggle; POST /admin/exchanges/:id/request | flag=true: adjustments on outbound; flag=false: no adjustments; final order matches last preview state |
| 53 | carry_over_promotions flag enabled before request (exchange) | same | flag=true before request: adjustments persist on final order even with exceeded usage limit |

## 7. Exchange Translations (exchanges/exchange-translation.spec.ts — 5 declarations)

| # | Declaration | Asserted Behavior |
|---|---|---|
| 54 | translate new items in exchange using order locale (fr-FR) | newItem.product_title="T-Shirt Medusa", variant_title="Moyen"; tax_line.description="Taux par défaut CA"; outbound shipping tax also translated |
| 55 | have original values when order has no locale | product_title="Medusa T-Shirt", product_description="A comfortable cotton t-shirt", variant_title="Medium"; tax description="CA Default Rate" |
| 56 | translate outbound and inbound shipping methods (fr-FR) | outbound.name="Expédition sortante"; inbound.name="Expédition de retour" |
| 57 | translate outbound and inbound shipping methods (de-DE) | outbound.name="Ausgehende Versand"; inbound.name="Rückversand" |
| 58 | have original shipping method names when no locale | outbound.name="Outbound shipping"; inbound.name="Return shipping" |

## 8. Order Edits Lifecycle (order-edits/order-edits.spec.ts — 20 declarations)

| # | Declaration | HTTP Method & Path | Asserted Response |
|---|---|---|---|
| 59 | Full flow test | POST /admin/order-edits; POST .../items; POST .../items/item/:id (multiple updates); POST .../request; POST .../confirm; GET /admin/orders/:id; GET /admin/orders/:id/changes | summary.current_order_total changes: 60→86.4→111.4→126.4→36.4; item actions track quantity_diff; after confirm: total=36.4, items=1; order_changes[0].actions=6, status="confirmed", confirmed_by starts with "user_" |
| 60 | should require shipping for new item without managed inventory | POST /admin/order-edits; POST .../items; POST .../items/item/:id (qty=0); POST .../request; POST .../confirm | Updated order has item with requires_shipping=true |
| 61 | should manage reservations on order edit | POST /admin/order-edits; POST .../items (add S); POST .../items/item/:id (remove M); POST .../items/item/:id (update L); POST .../request; POST .../confirm | items: L shirt qty=2, S shirt qty=1; reservations: large=2, small=1 |
| 62 | should manage inventory across locations | POST /admin/order-edits; POST .../items (add L from locationTwo); POST .../request; POST .../confirm | items.length=3, L shirt qty=2 |
| 63 | should confirm edit with out-of-stock item with allow_backorder | POST /admin/order-edits; POST .../items `{quantity:15, allow_backorder:true}`; POST .../request; POST .../confirm | 200; reservations: small qty=15 |
| 64 | should only restore reservations deleted by failed edit confirmation | POST /admin/order-edits (x2); POST .../items/item/:id (qty=1 then qty=50) | First edit succeeds (qty=1); second fails 400 "Not enough stock"; original reservation (qty=1) preserved |
| 65 | should add a shipping method through an order edit | POST /admin/order-edits; POST .../shipping-method `{shipping_option_id, custom_amount:5}`; POST .../request; POST .../confirm; GET /admin/orders/:id | shipping_methods.length=2 (amounts 10 and 5); order_changes status=confirmed |
| 66 | should remove shipping method when edit is canceled | POST /admin/order-edits; POST .../shipping-method; DELETE /admin/order-edits/:id | After cancel: only original shipping method remains (amount=10) |
| 67 | should store no_notification on the order change | POST /admin/order-edits; POST .../shipping-method; POST .../request `{no_notification:true}`; POST .../confirm; GET /admin/orders/:id/changes | order_change.no_notification=true; event data includes no_notification=true |
| 68 | should create new payment collection if order has authorized collection | POST /admin/order-edits; POST .../items; POST .../confirm | Original payment_collection status="canceled"; new one status="not_paid", amount=order.total |
| 69 | should update adjustments when adding a new item | POST /admin/order-edits; POST /admin/order-changes/:id `{carry_over_promotions:true}`; POST .../items | total=21.78, original_total=24.2; adjustments: [1] and [1.2] |
| 70 | should apply customer group and collection rules on new items | POST /admin/order-edits; POST /admin/order-changes/:id; POST .../items | collectionItem.adjustments=[{amount:5}]; nonCollectionItem.adjustments=[] |
| 71 | should update adjustments when updating an item | POST /admin/order-edits; POST /admin/order-changes/:id; POST .../items; POST .../items/item/:id | Adjustments recalculated on quantity change |
| 72 | should update adjustments when removing an item | POST /admin/order-edits; POST .../items; POST .../items/item/:id (qty=0) | Adjustments recalculated after item removal |
| 73 | should update adjustments correctly when adding items in 2 consecutive edits | Two sequential POST /admin/order-edits lifecycles | Adjustments accumulate correctly across edits |
| 74 | should update adjustments when 2 promotions applied (fixed + percentage) | POST /admin/order-edits; POST .../items | Both promotion adjustments present on new item |
| 75 | should update adjustments when adding then updating then removing original item | POST /admin/order-edits; POST .../items; POST .../items/item/:id (update); POST .../items/item/:id (remove) | Adjustments track through add/update/remove cycle |
| 76 | should not create adjustments when adding new item if promotion disabled | POST /admin/order-edits; POST .../items | No adjustments on new item when promotion is not active |
| 77 | should add, remove, and add buy-get adjustment depending on quantity | POST /admin/order-edits; POST .../items; POST .../items/item/:id (vary qty) | Buy-get promotion adjustments appear/disappear based on buy-rule product quantity |
| 78 | should maintain shipping method adjustments when adding item with promotion targeting shipping | POST /admin/order-edits; POST .../items | Shipping method adjustments preserved when new items added |

## 9. Order Edit Tax Data (order-edits/order-edit-tax-data.spec.ts — 1 declaration)

| # | Declaration | HTTP Method & Path | Asserted Response |
|---|---|---|---|
| 79 | should persist provider data on tax lines after order edit retax | POST /admin/order-edits; POST .../items; POST .../request; POST .../confirm; GET /admin/orders/:id | tax_lines[].code="GB_STD", rate=20, provider_id="tax-data-provider", data={state_rate:4.0, county_rate:3.0, city_rate:1.9} — both in preview and confirmed order |

## 10. Order Edit Translations (order-edits/order-edit-translation.spec.ts — 6 declarations)

| # | Declaration | Asserted Behavior |
|---|---|---|
| 80 | translate new items added during order edit (fr-FR) | New item title/description translated per order locale |
| 81 | have original values when order has no locale | Original product title/description preserved |
| 82 | translate shipping method added during order edit (fr-FR) | Shipping method name translated |
| 83 | have original shipping method name when no locale | Original shipping method name |
| 84 | translate shipping method tax lines when adding with locale | Tax line description translated |
| 85 | use original tax line description when no locale | Original tax line description |

## 11. Order Changes (order-changes/order-changes.spec.ts — 2 declarations)

| # | Declaration | HTTP Method & Path | Request Body | Asserted Response |
|---|---|---|---|---|
| 86 | should accept and persist internal_note on an order change | POST /admin/order-edits; POST /admin/order-changes/:id | `{order_id, description}`; `{internal_note:"Test internal note"}` | 200: order_change.internal_note="Test internal note" |
| 87 | should accept null internal_note (clearing the note) | POST /admin/order-edits; POST /admin/order-changes/:id (set note); POST /admin/order-changes/:id (clear note) | `{internal_note:"Temp note"}` then `{internal_note:null}` | 200: order_change.internal_note=null |

## 12. Refund Reasons (refund-reason/refund-reason.spec.ts — 7 declarations)

| # | Declaration | HTTP Method & Path | Request Body | Asserted Response |
|---|---|---|---|---|
| 88 | should list refund reasons and query count | GET /admin/refund-reasons | — | 200: count=5 (3 defaults + 2 seeded); refund_reasons contains Customer Care Adjustment, Shipping Issue, Pricing Error, too_big, too_small |
| 89 | should list refund-reasons with specific query | GET /admin/refund-reasons?q=1 | — | 200: count=1; contains "reason 1 - too big" |
| 90 | should create a refund reason | POST /admin/refund-reasons | `{label, code, description}` | 200: refund_reason matches all fields |
| 91 | should correctly update refund reason | POST /admin/refund-reasons/:id | `{label, code, description}` | 200: refund_reason matches updated fields |
| 92 | should fetch a refund reason | GET /admin/refund-reasons/:id | — | 200: refund_reason.id matches |
| 93 | should remove refund reasons | DELETE /admin/refund-reasons/:id | — | `{id, object:"refund_reason", deleted:true}`; subsequent GET returns 404 "not_found" |
| 94 | updateRefundReasonsWorkflow — should not call listRefundReasons when data is empty | Workflow (not HTTP) | `[]` | result=[]; listRefundReasons not called |

## Response Shape Notes

### Common Envelope Patterns

- **Return create**: `{return: {id, order_id, status, created_by, ...}, order: {order_change: {id, return_id, change_type, status, description, order_id}}}`
- **Return request items**: `{order_preview: {id, items: [{id, title, unit_price, quantity, subtotal, total, fulfilled_total, return_requested_total, detail: {quantity, return_requested_quantity}, actions: [...]}], shipping_methods: [...], summary: {transaction_total, current_order_total, pending_difference, paid_total, refunded_total}}}`
- **Return request confirm**: `{return: {id, status:"requested", requested_at, items: [{reason: {id, value, label, description}}]}, order_preview: {...}}`
- **Return receive**: `{order: {order_change: {return_id, change_type:"return_receive", status, internal_note}}}`
- **Return receive confirm**: `{return: {items: [{received_quantity, damaged_quantity}], status: "received"|"partially_received"}}`
- **Claim create**: `{claim: {id, order_id, type, created_by, description, ...}, order_preview: {...}}`
- **Claim request**: `{return: {...}}` (creates return linked to claim)
- **Claim get**: `{claim: {id, created_at, updated_at, canceled_at, type, order_id, return_id, display_id, order_version, refund_amount, additional_items, claim_items}}`
- **Exchange create**: `{exchange: {id, order_id, created_by, ...}, order_preview: {...}}`
- **Exchange request**: `{exchange: {return_id, ...}}`
- **Order edit create**: `{order_change: {id, order_id, ...}}`
- **Order edit items**: `{order_preview: {items: [...], summary: {current_order_total, original_order_total}}}`
- **Order edit request**: `{order_preview: {order_change: {status: "requested"}}}` or `{order_change: {status: "requested"}}`
- **Order edit confirm**: `{order_preview: {...}}`
- **Order change update**: `{order_change: {internal_note, ...}}`
- **Refund reason CRUD**: `{refund_reason: {id, label, code, description}}` or `{refund_reasons: [...], count}` or `{id, object:"refund_reason", deleted:true}`
- **Delete return reason**: `{id, object:"return_reason", deleted:true}`
- **Store return create**: `{return: {id, order_id, status, requested_at, items: [{id, item_id, quantity, reason_id}], shipping_methods: [{id, shipping_option_id, name}]}}`

### Key Invariants

- Return status progression: open → requested → partially_received → received
- Claim cancellation requires all fulfillments canceled first
- Exchange request requires at least 1 inbound and 1 outbound item
- Order edit confirm triggers tax recalculation (retax)
- carry_over_promotions flag on order change controls whether promotions apply to new items
- Translation lookup uses order.locale to resolve shipping_option and tax_rate translations
- Inbound shipping method removal is automatic when all inbound items are removed
- Outbound shipping method removal is automatic when all outbound items are removed
- Reservation management: order edit confirm creates/updates reservations; failed confirm restores only the reservations it deleted
- Inventory stocked_quantity is restored on return receive confirm (only for non-damaged items)
