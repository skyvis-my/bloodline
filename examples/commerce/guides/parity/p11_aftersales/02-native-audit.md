# P11 After-Sales: Native State Audit

Lane scope: returns, claims, exchanges, refunds, refund reasons, return reasons, order edits, order changes.
Upstream specs: returns/returns.spec.ts, returns/return-translation.spec.ts, returns/returns-translations.spec.ts, claims/claims.spec.ts, claims/claims-translations.spec.ts, exchanges/exchanges.spec.ts, exchanges/exchange-translation.spec.ts, refund-reason/refund-reason.spec.ts, order-edits/order-edits.spec.ts, order-edits/order-edit-tax-data.spec.ts, order-edits/order-edit-translation.spec.ts, order-changes/order-changes.spec.ts.

## Existing shop SQL functions (do not duplicate)

### Return reasons and refund reasons (native/admin/orders/10_reasons.sql)
- `shop.validate_reason_wording` -- shared input validation
- `shop.api_get_return_reasons` -- GET /admin/return-reasons
- `shop.api_get_return_reasons_one` -- GET /admin/return-reasons/{id}
- `shop.api_reasons_create` -- POST /admin/return-reasons (admin/ ReasonsCreate)
- `shop.api_reasonedit_update` -- POST /admin/return-reasons/{id} (admin/ Reasonedit)
- `shop.api_reasonedit_delete` -- DELETE /admin/return-reasons/{id}
- `shop.refund_reason_json` -- JSON serializer for refund_reason
- `shop.api_get_refund_reasons` -- GET /admin/refund-reasons
- `shop.api_get_refund_reasons_one` -- GET /admin/refund-reasons/{id}
- `shop.api_post_refund_reasons` -- POST /admin/refund-reasons
- `shop.api_post_refund_reasons_one` -- POST /admin/refund-reasons/{id}
- `shop.api_delete_refund_reasons_one` -- DELETE /admin/refund-reasons/{id}

### Returns (native/admin/orders/30_returns.sql, native/sql/64_returns.sql)
- `shop.admin_return_status` -- status mapping (open->draft, canceled+withdrawn->withdrawn, etc.)
- `shop.admin_return_lock` -- parent-order lock for return mutations
- `shop.admin_return_expect` -- version check
- `shop.admin_return_touch` -- version bump
- `shop.admin_return_actions` -- action list serializer
- `shop.admin_return_document` -- full return document builder
- `shop.admin_return_get` -- single return fetch
- `shop.api_get_returns_one` -- GET /admin/returns/{id}
- `shop.api_get_returns` -- GET /admin/returns
- `shop.admin_return_options` -- input validation for return transitions
- `shop.api_return_begin` -- POST /admin/returns (draft creation)
- `shop.admin_return_request_items` -- request-phase item validation
- `shop.admin_return_release` -- stock release on withdrawal
- `shop.admin_return_receipt` -- receipt logic with stock restoration
- `shop.admin_return_transition` -- generic phase transition
- `shop.api_post_returns_one_cancel` -- POST /admin/returns/{id}/cancel
- `shop.api_return_update` -- POST /admin/returns/{id}
- `shop.api_return_request` -- POST /admin/returns/{id}/request
- `shop.api_return_withdraw` -- DELETE /admin/returns/{id}/request
- `shop.api_return_receive` -- POST /admin/returns/{id}/receive
- `shop.api_return_undo` -- DELETE /admin/returns/{id}/receive
- `shop.api_return_confirm` -- POST /admin/returns/{id}/receive/confirm
- `shop.return_document` -- store return serializer (native/sql/64_returns.sql)
- `shop.return_create` -- POST /store/returns
- `shop.return_approve` -- POST /admin/returns/{id}/approve

### Return actions (native/admin/orders/31_return_actions.sql)
- `shop.admin_return_action_edit` -- shared action add/edit/remove
- `shop.api_return_request_items_add/edit/remove`
- `shop.api_return_receive_items_add/edit/remove`
- `shop.api_return_dismiss_items_add/edit/remove`
- `shop.api_return_shipping_method_add/edit/remove`

### Claims (native/admin/orders/20_claims.sql, 21_claim_actions.sql)
- `shop.claims_summary` -- claim document serializer
- `shop.api_claims_list` -- GET /admin/claims
- `shop.api_claims_get` -- GET /admin/claims/{id}
- `shop.api_claims_create` -- POST /admin/claims
- `shop.claims_lock` -- order lock for claim mutations
- `shop.claims_move` -- state transition helper
- `shop.api_claim_request` -- POST /admin/claims/{id}/request
- `shop.api_claim_withdraw` -- DELETE /admin/claims/{id}/request
- `shop.api_claim_cancel` -- POST /admin/claims/{id}/cancel
- `shop.claim_action_items` -- product lookup for claim items
- `shop.claim_action_materialize` -- action row builder
- `shop.claim_action_mutate` -- shared action add/edit/remove
- `shop.api_claim_claim_items_add/edit/remove`
- `shop.api_claim_inbound_items_add/edit/remove`
- `shop.api_claim_inbound_shipping_method_add/edit/remove`
- `shop.api_claim_outbound_items_add/edit/remove`
- `shop.api_claim_outbound_shipping_method_add/edit/remove`

### Exchanges (native/admin/edits/40_exchanges.sql, 41_exchange_actions.sql)
- `shop.exchange_summary` -- exchange document serializer
- `shop.exchange_document` -- full exchange with order preview
- `shop.exchange_lock` -- order lock for exchange mutations
- `shop.exchange_expected` -- version check
- `shop.exchange_bump` -- version increment
- `shop.api_exchanges_list` -- GET /admin/exchanges
- `shop.api_exchanges_get` -- GET /admin/exchanges/{id}
- `shop.api_exchanges_create` -- POST /admin/exchanges
- `shop.exchange_transition` -- state transition
- `shop.api_exchange_request` -- POST /admin/exchanges/{id}/request
- `shop.api_exchange_withdraw` -- DELETE /admin/exchanges/{id}/request
- `shop.api_exchange_cancel` -- POST /admin/exchanges/{id}/cancel
- `shop.exchange_action` -- shared action add/edit/remove
- `shop.api_exchange_inbound_items_add/edit/remove`
- `shop.api_exchange_inbound_shipping_method_add/edit/remove`
- `shop.api_exchange_outbound_items_add/edit/remove`
- `shop.api_exchange_outbound_shipping_method_add/edit/remove`

### Refunds (native/admin/orders/41_refunds.sql, native/sql/42_refund.sql)
- `shop.order_refund_collections` -- payment collection lookup
- `shop.order_refund_entries` -- refund row serializer
- `shop.api_refunds_list` -- GET /admin/refunds
- `shop.api_refunds_get` -- GET /admin/refunds/{id}
- `shop.api_refunds_create` -- POST /admin/refunds
- `shop.api_get_payments` -- GET /admin/payments
- `shop.api_get_payments_payment_providers` -- GET /admin/payments/payment-providers
- `shop.record_refund` -- refund recording (native/sql/42_refund.sql)
- `shop.refund` -- POST /admin/payments/{id}/refund handler

### Order edits (native/admin/edits/30_orders.sql, 31_order_actions.sql)
- `shop.edit_id` -- external ID mapper
- `shop.edit_locked` -- order lock for edit mutations
- `shop.edit_document` -- edit document serializer
- `shop.edit_expect` -- version check
- `shop.api_get_order_edits` -- GET /admin/order-edits
- `shop.api_get_order_edits_one` -- GET /admin/order-edits/{id}
- `shop.api_post_order_edits` -- POST /admin/order-edits
- `shop.api_delete_order_edits_one` -- DELETE /admin/order-edits/{id}
- `shop.api_get_order_changes` -- GET /admin/order-changes (reuses events)
- `shop.api_get_order_changes_one` -- GET /admin/order-changes/{id} (notification-based)
- `shop.edit_turn` -- generic status transition
- `shop.api_order_actions_request` -- POST /admin/order-edits/{id}/request
- `shop.api_order_changes_cancel` -- POST /admin/order-changes/{id}/cancel
- `shop.edit_set_status` -- order status transition helper
- `shop.api_post_order_edits_one_confirm` -- POST /admin/order-edits/{id}/confirm
- `shop.edit_reprice_payment` -- payment repricing after edit
- `shop.edit_write_order` -- applies edit actions to order
- `shop.api_order_actions_apply` -- POST /admin/order-changes/{id} (apply)
- `shop.edit_action_input` -- action input validation
- `shop.edit_stage_item` -- item action staging
- `shop.edit_stage_shipping` -- shipping action staging
- `shop.edit_stage` -- shared action dispatch

## Per-capability audit

### 1. Returns lifecycle (COVERED)
- **POST /admin/returns** -- `shop.api_return_begin` at native/admin/orders/30_returns.sql:160. Creates draft return, requires delivered order, rejects duplicate drafts (409), tenant-scoped.
- **POST /admin/returns/{id}** -- `shop.api_return_update` at 30_returns.sql:468. Updates location_id, bumps version.
- **POST /admin/returns/{id}/request** -- `shop.api_return_request` at 30_returns.sql:473. Transitions to requested, validates items present.
- **DELETE /admin/returns/{id}/request** -- `shop.api_return_withdraw` at 30_returns.sql:478. Withdraws to withdrawn status.
- **POST /admin/returns/{id}/receive** -- `shop.api_return_receive` at 30_returns.sql:483. Enters receiving phase.
- **DELETE /admin/returns/{id}/receive** -- `shop.api_return_undo` at 30_returns.sql:488. Undoes receipt, clears actions.
- **POST /admin/returns/{id}/receive/confirm** -- `shop.api_return_confirm` at 30_returns.sql:493. Confirms receipt, restocks items, replays.
- **POST /admin/returns/{id}/cancel** -- `shop.api_post_returns_one_cancel` at 30_returns.sql:452.
- **GET /admin/returns, GET /admin/returns/{id}** -- `shop.api_get_returns` / `shop.api_get_returns_one`.
- **Response fields**: id, status (draft/requested/receiving/received/withdrawn/cancelled), version, location_id, actions, order_preview.
- **Rejects**: anonymous (401), shopper (403), cross-tenant (404), undelivered order (409), duplicate draft (409), empty request (409), stale version (412).
- **Blood tests**: `orders_returns()` in native/admin/orders/returns.blood, `orders_return_actions()` in native/admin/orders/return_actions.blood.

### 2. Return action items (COVERED)
- **POST/DELETE /admin/returns/{id}/request-items/{action_id}** -- `shop.api_return_request_items_add/edit/remove` at 31_return_actions.sql:203-215.
- **POST/DELETE /admin/returns/{id}/receive-items/{action_id}** -- at 31_return_actions.sql:221-233.
- **POST/DELETE /admin/returns/{id}/dismiss-items/{action_id}** -- at 31_return_actions.sql:239-251.
- **POST/DELETE /admin/returns/{id}/shipping-method/{action_id}** -- at 31_return_actions.sql:257-269.
- All use shared `shop.admin_return_action_edit` at 31_return_actions.sql:1.
- **Rejects**: wrong phase (409), over-request (409), stale version (412), cross-tenant (404).

### 3. Store returns (COVERED)
- **POST /store/returns** -- `shop.return_create` at native/sql/64_returns.sql:26. Authenticated shopper, creates return from own order.
- **POST /admin/returns/{id}/approve** -- `shop.return_approve` at native/sql/64_returns.sql:176.

### 4. Return reasons (COVERED)
- **GET /admin/return-reasons, GET /admin/return-reasons/{id}** -- `shop.api_get_return_reasons` / `shop.api_get_return_reasons_one` at 10_reasons.sql:16-24.
- **POST /admin/return-reasons** -- `shop.api_reasons_create` at 10_reasons.sql:26. Validates value uniqueness, label, description.
- **POST /admin/return-reasons/{id}** -- `shop.api_reasonedit_update` at 10_reasons.sql:50.
- **DELETE /admin/return-reasons/{id}** -- `shop.api_reasonedit_delete` at 10_reasons.sql:74.
- **GET /store/return-reasons, GET /store/return-reasons/{id}** -- `shop.return_list_reason` / `shop.return_get_reason` at native/sql/64_returns.sql:210-225.

### 5. Refund reasons (COVERED)
- **GET /admin/refund-reasons, GET /admin/refund-reasons/{id}** -- `shop.api_get_refund_reasons` / `shop.api_get_refund_reasons_one` at 10_reasons.sql:93-111.
- **POST /admin/refund-reasons** -- `shop.api_post_refund_reasons` at 10_reasons.sql:113. Validates id code, label, description.
- **POST /admin/refund-reasons/{id}** -- `shop.api_post_refund_reasons_one` at 10_reasons.sql:139.
- **DELETE /admin/refund-reasons/{id}** -- `shop.api_delete_refund_reasons_one` at 10_reasons.sql:154.
- **Response fields**: id (code), label, description, created_at, updated_at.

### 6. Payment refunds (COVERED)
- **GET /admin/refunds, GET /admin/refunds/{id}** -- `shop.api_refunds_list` / `shop.api_refunds_get` at 41_refunds.sql:37-57.
- **POST /admin/refunds** -- `shop.api_refunds_create` at 41_refunds.sql:59. Validates amount against captured, trims reason.
- **POST /admin/payments/{id}/refund** -- `shop.refund` at native/sql/42_refund.sql:14. Session-level refund with replay.
- **Response fields**: id, order_id, currency, amount, reason.
- **Rejects**: shopper (403), cross-tenant (404), over-balance (409), non-numeric amount (400).
- **Blood tests**: `orders_refunds()` in native/admin/orders/refunds.blood.

### 7. Claims lifecycle (COVERED)
- **POST /admin/claims** -- `shop.api_claims_create` at 20_claims.sql:68. Creates draft with kind (refund/fulfillment), amount, note.
- **GET /admin/claims, GET /admin/claims/{id}** -- `shop.api_claims_list` / `shop.api_claims_get` at 20_claims.sql:20-66.
- **POST /admin/claims/{id}/request** -- `shop.api_claim_request` at 20_claims.sql:188.
- **DELETE /admin/claims/{id}/request** -- `shop.api_claim_withdraw` at 20_claims.sql:193.
- **POST /admin/claims/{id}/cancel** -- `shop.api_claim_cancel` at 20_claims.sql:198.
- **Response fields**: id, order_id, kind, amount, currency, note, status (draft/requested/cancelled/withdrawn), version, actions, order_preview.
- **Rejects**: shopper (403), cross-tenant (404), zero amount (400), over-balance (409), cancel draft (409), stale version (412).
- **Blood tests**: `orders_claims()` in native/admin/orders/claims.blood.

### 8. Claim actions (COVERED)
- **All 15 claim action endpoints** -- `shop.api_claim_claim_items_add/edit/remove`, `shop.api_claim_inbound_items_add/edit/remove`, `shop.api_claim_inbound_shipping_method_add/edit/remove`, `shop.api_claim_outbound_items_add/edit/remove`, `shop.api_claim_outbound_shipping_method_add/edit/remove` at 21_claim_actions.sql:288-358.
- Shared `shop.claim_action_mutate` at 21_claim_actions.sql:51.
- **Blood tests**: admin_modules.blood exercises claim action lanes.

### 9. Exchanges lifecycle (COVERED)
- **POST /admin/exchanges** -- `shop.api_exchanges_create` at 40_exchanges.sql:112. Creates draft with product_id, replacement, quantity, note.
- **GET /admin/exchanges, GET /admin/exchanges/{id}** -- `shop.api_exchanges_list` / `shop.api_exchanges_get` at 40_exchanges.sql:88-110.
- **POST /admin/exchanges/{id}/request** -- `shop.api_exchange_request` at 40_exchanges.sql:194.
- **DELETE /admin/exchanges/{id}/request** -- `shop.api_exchange_withdraw` at 40_exchanges.sql:199.
- **POST /admin/exchanges/{id}/cancel** -- `shop.api_exchange_cancel` at 40_exchanges.sql:204.
- **Response fields**: id, order_id, status (draft/requested/cancelled/withdrawn), version, product_id, replacement, quantity, note, actions, order_preview.
- **Rejects**: shopper (403), cross-tenant (404), oversized quantity (409), stale version (412), late withdraw (409).
- **Blood tests**: `edits_exchanges()` in native/admin/edits/exchanges.blood.

### 10. Exchange actions (COVERED)
- **All 12 exchange action endpoints** -- `shop.api_exchange_inbound_items_add/edit/remove`, `shop.api_exchange_inbound_shipping_method_add/edit/remove`, `shop.api_exchange_outbound_items_add/edit/remove`, `shop.api_exchange_outbound_shipping_method_add/edit/remove` at 41_exchange_actions.sql:215-292.
- Shared `shop.exchange_action` at 41_exchange_actions.sql:1.
- **Blood tests**: `edits_exchange_actions()` in native/admin/edits/exchange_actions.blood.

### 11. Order edits lifecycle (COVERED)
- **POST /admin/order-edits** -- `shop.api_post_order_edits` at 30_orders.sql:95. Creates edit with id, order_id, requested status, note.
- **GET /admin/order-edits, GET /admin/order-edits/{id}** -- `shop.api_get_order_edits` / `shop.api_get_order_edits_one` at 30_orders.sql:70-93.
- **DELETE /admin/order-edits/{id}** -- `shop.api_delete_order_edits_one` at 30_orders.sql:132.
- **POST /admin/order-edits/{id}/confirm** -- `shop.api_post_order_edits_one_confirm` at 30_orders.sql:231.
- **POST /admin/order-edits/{id}/request** -- `shop.api_order_actions_request` at 30_orders.sql:187.
- **Response fields**: edit.id, edit.order_id, edit.status (proposed/applied/cancelled), edit.requested, edit.note, edit.version, edit.actions.
- **Rejects**: shopper (403), cross-tenant (404), stale version (412), missing option (404), wrong phase (409).
- **Blood tests**: `edits_order_actions()` in native/admin/edits/order_actions.blood.

### 12. Order edit actions (COVERED)
- **POST /admin/order-edits/{id}/items** -- `shop.api_order_actions_items_add` at 31_order_actions.sql:263.
- **POST /admin/order-edits/{id}/items/{child}** -- `shop.api_order_actions_items_one` at 31_order_actions.sql:268.
- **DELETE /admin/order-edits/{id}/items/{child}** -- `shop.api_order_actions_items_drop` at 31_order_actions.sql:273.
- **POST /admin/order-edits/{id}/items/item/{child}** -- `shop.api_order_actions_items_item` at 31_order_actions.sql:278.
- **POST/DELETE /admin/order-edits/{id}/shipping-method/{child}** -- at 31_order_actions.sql:283-293.
- **POST /admin/order-edits/{id}/shipping-method/method/{child}** -- at 31_order_actions.sql:298.

### 13. Order changes (PARTIAL)
- **POST /admin/order-changes/{id}** (apply) -- `shop.api_order_actions_apply` at 30_orders.sql:542. Transitions requested->confirmed, applies actions to order, reprices payment.
- **POST /admin/order-changes/{id}/cancel** -- `shop.api_order_changes_cancel` at 30_orders.sql:196. Transitions requested->canceled, soft-deletes actions.
- **GET /admin/order-changes** -- `shop.api_get_order_changes` at 30_orders.sql:142. Reuses event feed.
- **GET /admin/order-changes/{id}** -- `shop.api_get_order_changes_one` at 30_orders.sql:147. Uses notification-based event log.
- **GET /admin/orders/{id}/changes** -- registered in operations.blood.
- **What it does NOT do**: The GET /admin/order-changes endpoint returns events from the outbox journal, not Medusa-style order_change records. The GET /admin/order-changes/{id} returns notification-based events, not the change document with internal_note. The POST /admin/order-changes/{id} endpoint accepts internal_note in the edit creation but the apply endpoint does not persist it separately on the change record.

### 14. Translation of after-sales documents (MISSING)
- No locale-based translation of shipping method names in return, claim, exchange or order edit contexts.
- No locale-based translation of tax line descriptions in after-sales contexts.
- The upstream specs (return-translation.spec.ts, returns-translations.spec.ts, claims-translations.spec.ts, exchange-translation.spec.ts, order-edit-translation.spec.ts) test French/German locale translation of shipping method names and tax line descriptions.
- The native implementation has a translation module (admin/pricing/translations.sql) but it does not integrate with after-sales document rendering.

### 15. Tax provider data on order edit retax (MISSING)
- The order-edit-tax-data.spec.ts tests persistence of provider data on tax lines after order edit retax.
- The native implementation uses configured tax calculation but does not persist provider-specific data on tax lines during edit retax.

### 16. Partial return receiving status (MISSING)
- The Medusa returns.spec.ts tests "partially_received" status when some items are received and others dismissed.
- The native implementation transitions directly to "received" on confirm. It does not track "partially_received" or accumulate damaged_quantity separately across batches.

### 17. Promotion carry_over_promotions flag (MISSING)
- The claims.spec.ts and exchanges.spec.ts test the carry_over_promotions flag for applying promotions to outbound items.
- The native implementation has no promotion engine integration for claims or exchanges.

### 18. Reservation and inventory management on order edit (MISSING)
- The order-edits.spec.ts tests managing reservations on order edit, inventory across locations, backorder handling, and reservation restoration on failed confirmation.
- The native implementation applies edit actions directly to order items but does not manage stock reservations or cross-location inventory during edit confirmation.

### 19. Adjustment calculations with promotions on order edit (MISSING)
- The order-edits.spec.ts extensively tests adjustment calculations when adding/updating/removing items with promotions, including fixed and percentage promotions, buy-get rules, and promotion targeting shipping methods.
- The native implementation does not recalculate promotion adjustments during order edit operations.

### 20. Payment collection creation on order edit (MISSING)
- The order-edits.spec.ts tests creating a new payment collection when the order has an authorized payment collection after an edit increases the total.
- The native `shop.edit_reprice_payment` at 30_orders.sql:253 adjusts the existing payment collection amount but does not create a new payment collection.

## Summary of existing Blood test coverage

| Test function | File | Covers |
|---|---|---|
| `orders_returns()` | native/admin/orders/returns.blood | Full return lifecycle: draft, request, receive, undo, dismiss, confirm, list, replay |
| `orders_return_actions()` | native/admin/orders/return_actions.blood | All return action lanes: request/receive/dismiss items and shipping method CRUD |
| `orders_claims()` | native/admin/orders/claims.blood | Claim lifecycle: create, request, cancel, withdraw, list, tenant isolation |
| `edits_exchanges()` | native/admin/edits/exchanges.blood | Exchange lifecycle: create, request, cancel, withdraw, list, tenant isolation |
| `edits_exchange_actions()` | native/admin/edits/exchange_actions.blood | All exchange action lanes: inbound/outbound items and shipping method CRUD |
| `edits_order_actions()` | native/admin/edits/order_actions.blood | Order edit actions: item add/edit/remove, shipping add/edit/remove, request |
| `orders_refunds()` | native/admin/orders/refunds.blood | Refund lifecycle: list, create, replay, payment session view |
| admin_modules.blood | storefront/admin/admin_modules.blood | Claim and exchange action integration with payment refund |
