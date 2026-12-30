# P11 Declaration Ledger — Returns, Claims, Exchanges, Refunds, Order Edits, Order Changes

94 upstream declarations from Medusa 2.25.6 integration specs.
One row per declaration. Status: COVERED (native SQL + Blood test exercises the behavior), PARTIAL (endpoint exists but specific upstream assertion is not implemented), MISSING (no native implementation of the asserted behavior).

| # | Spec & declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|
| 1 | returns.spec.ts: Full flow with 2 orders | POST /admin/returns; GET /admin/returns | COVERED | native/admin/orders/30_returns.sql:160 (shop.api_return_begin); native/admin/orders/returns.blood (orders_returns) | — |
| 2 | returns.spec.ts: Initiate a return | POST /admin/returns; .../request-items; .../shipping-method; .../request; GET .../id; GET /preview | COVERED | 30_returns.sql:473 (shop.api_return_request); native/admin/orders/return_actions.blood (orders_return_actions) | — |
| 3 | returns.spec.ts: Cancel a return request | DELETE /admin/returns/:id/request | COVERED | 30_returns.sql:478 (shop.api_return_withdraw); returns.blood verifies withdraw then 404 on re-request | — |
| 4 | returns.spec.ts: Receive the return | POST .../receive; .../receive-items; .../dismiss-items; .../receive/confirm | COVERED | 30_returns.sql:483/493 (shop.api_return_receive/confirm); returns.blood exercises receive+dismiss+confirm | — |
| 5 | returns.spec.ts: Receive in multiple batches | POST .../receive; .../receive-items; .../receive/confirm (x2) | PARTIAL | 30_returns.sql:483/493 — receive/confirm works but transitions directly to "received"; no partially_received status | Implement partially_received status when received_quantity < requested_quantity after confirm |
| 6 | returns.spec.ts: Accumulate damage quantity across batches | POST .../receive; .../dismiss-items or receive-items; .../receive/confirm | MISSING | 02-native-audit.md section 16 — native does not track damaged_quantity separately across batches | Add damaged_quantity accumulation in shop.admin_return_receipt and expose in return items |
| 7 | returns.spec.ts: Confirm return request (block 1) | POST .../request-items; .../request | COVERED | 30_returns.sql:473 (shop.api_return_request); return_actions.blood | — |
| 8 | returns.spec.ts: Confirm return request with shipping (block 1) | POST .../request-items; .../shipping-method; .../request | COVERED | 31_return_actions.sql:257 (shop.api_return_shipping_method_add); return_actions.blood | — |
| 9 | returns.spec.ts: Confirm return request (block 2) | same as #7 | COVERED | same as #7 | — |
| 10 | returns.spec.ts: Confirm return request with shipping (block 2) | same as #8 | COVERED | same as #8 | — |
| 11 | returns.spec.ts: Gets a return reason | GET /admin/return-reasons/:id | COVERED | native/admin/orders/10_reasons.sql (shop.api_get_return_reasons_one); p11_write_checks.blood p11_return_reasons_crud | — |
| 12 | returns.spec.ts: Updates a return reason | POST /admin/return-reasons/:id | COVERED | 10_reasons.sql (shop.api_reasonedit_update); p11_write_checks.blood p11_return_reasons_crud | — |
| 13 | returns.spec.ts: Deletes a return reason | DELETE /admin/return-reasons/:id | COVERED | 10_reasons.sql (shop.api_reasonedit_delete); p11_write_checks.blood verifies object=return_reason, deleted=true | — |
| 14 | returns.spec.ts: Request a return (Store) | POST /store/returns | COVERED | native/sql/64_returns.sql:26 (shop.return_create); p11_write_checks.blood p11_store_returns | — |
| 15 | return-translation.spec.ts: Translate return shipping method name (fr-FR) | POST .../shipping-method → preview | MISSING | 02-native-audit.md section 14 — no locale-based translation of shipping method names in return context | Integrate admin/pricing/translations.sql with return document rendering |
| 16 | return-translation.spec.ts: Original name when no locale | same | MISSING | same | same |
| 17 | return-translation.spec.ts: Original name when locale has no translation | same | MISSING | same | same |
| 18 | return-translation.spec.ts: Translate shipping method with custom price | POST .../shipping-method with custom_amount | MISSING | same | same |
| 19 | return-translation.spec.ts: Keep translation after confirming return | GET /admin/orders/:id | MISSING | same | same |
| 20 | returns-translations.spec.ts: Translate shipping method tax lines (fr-FR) | POST lifecycle → GET /admin/orders/:id | MISSING | 02-native-audit.md section 14 — no locale-based tax line description translation | Integrate translation module with tax line rendering in returns |
| 21 | returns-translations.spec.ts: Original tax line description when no locale | same | MISSING | same | same |
| 22 | claims.spec.ts: Verify order summary | GET /admin/orders/:id | COVERED | native/admin/orders/ (order summary in order document); p11_write_checks.blood p11_claims_lifecycle | — |
| 23 | claims.spec.ts: Complete flow with fulfilled items (inbound+outbound) | POST /admin/claims; .../request; GET .../id; POST /fulfillments | COVERED | native/admin/orders/20_claims.sql:68 (shop.api_claims_create); 20_claims.sql:188 (shop.api_claim_request); p11_write_checks.blood p11_claims_lifecycle | — |
| 24 | claims.spec.ts: Cancel flow | POST /admin/fulfillments/:id/cancel; POST /admin/claims/:id/cancel | COVERED | 20_claims.sql:198 (shop.api_claim_cancel); p11_write_checks.blood verifies canceled_at | Fulfillment cancellation prerequisite validation (p11_sql_policy.sql has p11_validate_claim_cancellation_prerequisites but not wired) |
| 25 | claims.spec.ts: Create payment collection & mark as paid | POST /admin/payment-collections; DELETE; .../mark-as-paid | COVERED | native/admin/orders/ (payment collection endpoints); p11_read_checks.blood p11_claims_payment_collection | — |
| 26 | claims.spec.ts: Complete flow (outbound only) | POST .../request; POST /fulfillments; .../shipments | COVERED | 20_claims.sql:188 (shop.api_claim_request); 21_claim_actions.sql (outbound items); p11_write_checks.blood | — |
| 27 | claims.spec.ts: Remove outbound shipping when items removed | DELETE .../outbound/items/:id | PARTIAL | 21_claim_actions.sql (shop.api_claim_outbound_items_add/edit/remove) — item removal works | Auto-removal of outbound shipping method when all outbound items are removed is not implemented |
| 28 | claims.spec.ts: Inbound only | POST .../claim-items; .../request; GET /admin/claims | COVERED | 21_claim_actions.sql (shop.api_claim_claim_items_add); 20_claims.sql (shop.api_claims_list); p11_write_checks.blood p11_claims_lifecycle | — |
| 29 | claims.spec.ts: Remove inbound shipping when inbound items removed | DELETE .../inbound/items/:id | PARTIAL | 21_claim_actions.sql (shop.api_claim_inbound_items_add/edit/remove) — item removal works | Auto-removal of inbound shipping method when all inbound items are removed is not implemented |
| 30 | claims.spec.ts: carry_over_promotions flag disabled | POST /admin/order-changes/:id; POST .../request | MISSING | 02-native-audit.md section 17 — no promotion engine integration for claims | Implement carry_over_promotions flag on order change and promotion adjustment calculation |
| 31 | claims.spec.ts: carry_over_promotions flag enabled | same | MISSING | same | same |
| 32 | claims.spec.ts: Get existing claim | GET /admin/claims/:id; GET /admin/claims/invalid-id | COVERED | 20_claims.sql (shop.api_claims_get); p11_write_checks.blood p11_claim_keys verifies 404 for invalid | — |
| 33 | claims.spec.ts: Get claim keys | GET /admin/claims/:id | COVERED | 20_claims.sql (shop.claims_summary); p11_write_checks.blood p11_claim_keys verifies all 12 required keys | — |
| 34 | claims.spec.ts: Get claim with claim items | GET /admin/claims/:id?fields=id,*claim_items | COVERED | 20_claims.sql (shop.api_claims_get); p11_write_checks.blood p11_claims_lifecycle | — |
| 35 | claims-translations.spec.ts: Translate tax lines (outbound, fr-FR) | POST .../outbound/items | MISSING | 02-native-audit.md section 14 — no locale-based tax line translation in claims | Integrate translation module with claim item tax line rendering |
| 36 | claims-translations.spec.ts: Original tax description when no locale | same | MISSING | same | same |
| 37 | claims-translations.spec.ts: Translate shipping tax lines (outbound, fr-FR) | POST .../outbound/shipping-method | MISSING | same | same |
| 38 | claims-translations.spec.ts: Original shipping tax when no locale | same | MISSING | same | same |
| 39 | claims-translations.spec.ts: Preserve tax translations on qty update | POST .../outbound/items/:id | MISSING | same | same |
| 40 | claims-translations.spec.ts: Translate inbound shipping name (fr-FR) | POST .../inbound/shipping-method | MISSING | same | Integrate translation module with claim inbound shipping rendering |
| 41 | claims-translations.spec.ts: Original inbound name when no locale | same | MISSING | same | same |
| 42 | claims-translations.spec.ts: Translate outbound shipping (fr-FR) | POST .../outbound/shipping-method | MISSING | same | Integrate translation module with claim outbound shipping rendering |
| 43 | claims-translations.spec.ts: Original outbound name when no locale | same | MISSING | same | same |
| 44 | claims-translations.spec.ts: Translate both inbound and outbound | both | MISSING | same | same |
| 45 | claims-translations.spec.ts: Keep translations after confirm | GET /admin/orders/:id | MISSING | same | same |
| 46 | exchanges.spec.ts: Full exchange flow | POST /admin/exchanges; .../inbound; .../outbound; .../request; POST /returns/.../receive | COVERED | native/admin/edits/40_exchanges.sql:112 (shop.api_exchanges_create); 40_exchanges.sql:194 (shop.api_exchange_request); native/admin/edits/exchanges.blood (edits_exchanges) | — |
| 47 | exchanges.spec.ts: Fail to add inbound shipping without price | POST .../inbound/shipping-method | COVERED | 41_exchange_actions.sql (shop.api_exchange_inbound_shipping_method_add); p11_deny_checks.blood p11_exchange_action_no_price | — |
| 48 | exchanges.spec.ts: Full flow with 2 orders | POST /admin/exchanges (x2); GET; POST .../cancel | COVERED | 40_exchanges.sql (shop.api_exchanges_create/list/cancel); p11_write_checks.blood p11_exchanges_lifecycle | — |
| 49 | exchanges.spec.ts: Remove outbound shipping when items removed | DELETE .../outbound/items/:id | PARTIAL | 41_exchange_actions.sql (shop.api_exchange_outbound_items_add/edit/remove) — item removal works | Auto-removal of outbound shipping when all outbound items removed not implemented |
| 50 | exchanges.spec.ts: Remove inbound shipping when items removed | DELETE .../inbound/items/:id | PARTIAL | 41_exchange_actions.sql (shop.api_exchange_inbound_items_add/edit/remove) — item removal works | Auto-removal of inbound shipping when all inbound items removed not implemented |
| 51 | exchanges.spec.ts: Update adjustments with inbound+outbound | POST .../request; POST /returns/.../receive/confirm | PARTIAL | 40_exchanges.sql — exchange request and receive work | Promotion adjustment recalculation (carry_over_promotions) not implemented; totals not recalculated |
| 52 | exchanges.spec.ts: carry_over_promotions disabled | POST /admin/order-changes/:id; POST .../request | MISSING | 02-native-audit.md section 17 — no promotion engine integration for exchanges | Implement carry_over_promotions flag for exchanges |
| 53 | exchanges.spec.ts: carry_over_promotions enabled | same | MISSING | same | same |
| 54 | exchange-translation.spec.ts: Translate new items (fr-FR) | POST .../outbound/items | MISSING | 02-native-audit.md section 14 — no locale-based translation of product titles in exchanges | Integrate translation module with exchange item rendering |
| 55 | exchange-translation.spec.ts: Original values when no locale | same | MISSING | same | same |
| 56 | exchange-translation.spec.ts: Translate shipping methods (fr-FR) | POST .../inbound+outbound/shipping-method | MISSING | same | Integrate translation module with exchange shipping rendering |
| 57 | exchange-translation.spec.ts: Translate shipping methods (de-DE) | same | MISSING | same | same |
| 58 | exchange-translation.spec.ts: Original shipping names when no locale | same | MISSING | same | same |
| 59 | order-edits.spec.ts: Full flow test | POST /admin/order-edits; .../items; .../request; .../confirm; GET /orders/:id; GET .../changes | COVERED | native/admin/edits/30_orders.sql:95 (shop.api_post_order_edits); 30_orders.sql:231 (shop.api_post_order_edits_one_confirm); p11_write_checks.blood p11_order_edits_lifecycle | — |
| 60 | order-edits.spec.ts: Require shipping for unmanaged inventory | POST .../items; .../request; .../confirm | COVERED | 30_orders.sql + 31_order_actions.sql — item staging and edit confirmation; p11_write_checks.blood | — |
| 61 | order-edits.spec.ts: Manage reservations on order edit | POST .../items (add/remove/update); .../confirm | MISSING | 02-native-audit.md section 18 — no stock reservation management during edit confirmation | Implement reservation create/update/delete during edit confirmation in shop.edit_write_order |
| 62 | order-edits.spec.ts: Manage inventory across locations | POST .../items (from locationTwo); .../confirm | MISSING | same | Implement cross-location inventory selection during edit item staging |
| 63 | order-edits.spec.ts: Confirm edit with allow_backorder | POST .../items {quantity:15, allow_backorder:true} | MISSING | same | Implement allow_backorder flag in edit item staging and reservation logic |
| 64 | order-edits.spec.ts: Only restore reservations from failed edit | POST .../items/item/:id (qty=1 then qty=50) | MISSING | same | Implement reservation rollback on failed edit confirmation |
| 65 | order-edits.spec.ts: Add shipping method through edit | POST .../shipping-method {custom_amount:5}; .../confirm | COVERED | native/admin/edits/31_order_actions.sql (shop.api_order_actions_shipping_add); p11_write_checks.blood p11_order_edits_lifecycle | — |
| 66 | order-edits.spec.ts: Remove shipping when edit canceled | DELETE /admin/order-edits/:id | COVERED | 30_orders.sql:132 (shop.api_delete_order_edits_one); p11_write_checks.blood p11_order_edits_lifecycle | — |
| 67 | order-edits.spec.ts: Store no_notification on order change | POST .../request {no_notification:true}; GET .../changes | COVERED | 30_orders.sql (edit request accepts no_notification); p11_read_checks.blood p11_order_edits_no_notification | — |
| 68 | order-edits.spec.ts: Create new payment collection after edit | POST .../confirm | MISSING | 02-native-audit.md section 20 — shop.edit_reprice_payment adjusts existing but does not create new collection | Implement new payment collection creation when edit increases order total |
| 69 | order-edits.spec.ts: Update adjustments when adding item | POST .../items; POST /order-changes/:id {carry_over_promotions:true} | MISSING | 02-native-audit.md section 19 — no promotion recalculation during edit | Implement promotion adjustment recalculation on edit item add |
| 70 | order-edits.spec.ts: Apply customer group and collection rules | POST .../items | MISSING | same | Implement customer group and collection rule targeting for edit items |
| 71 | order-edits.spec.ts: Update adjustments when updating item | POST .../items/item/:id | MISSING | same | Implement promotion adjustment recalculation on edit item update |
| 72 | order-edits.spec.ts: Update adjustments when removing item | POST .../items/item/:id (qty=0) | MISSING | same | Implement promotion adjustment recalculation on edit item remove |
| 73 | order-edits.spec.ts: Adjustments across 2 consecutive edits | Two sequential edit lifecycles | MISSING | same | Implement adjustment accumulation across sequential edits |
| 74 | order-edits.spec.ts: 2 promotions (fixed + percentage) | POST .../items | MISSING | same | Implement multi-promotion adjustment calculation |
| 75 | order-edits.spec.ts: Add/update/remove original item adjustments | POST .../items; .../items/item/:id | MISSING | same | Implement adjustment tracking through add/update/remove cycle |
| 76 | order-edits.spec.ts: No adjustments when promotion disabled | POST .../items | MISSING | same | Implement promotion active-check before creating adjustments |
| 77 | order-edits.spec.ts: Buy-get adjustment by quantity | POST .../items; .../items/item/:id | MISSING | same | Implement buy-get promotion adjustment logic |
| 78 | order-edits.spec.ts: Shipping method adjustments preserved | POST .../items | MISSING | same | Implement shipping-target promotion adjustment preservation |
| 79 | order-edit-tax-data.spec.ts: Persist provider data on tax lines | POST .../confirm; GET /admin/orders/:id | MISSING | 02-native-audit.md section 15 — no tax provider data persistence during retax | Implement provider data (state_rate, county_rate, city_rate) persistence on tax lines during edit retax |
| 80 | order-edit-translation.spec.ts: Translate new items (fr-FR) | POST .../items | MISSING | 02-native-audit.md section 14 — no locale-based translation of items in edits | Integrate translation module with order edit item rendering |
| 81 | order-edit-translation.spec.ts: Original values when no locale | same | MISSING | same | same |
| 82 | order-edit-translation.spec.ts: Translate shipping method (fr-FR) | POST .../shipping-method | MISSING | same | Integrate translation module with order edit shipping rendering |
| 83 | order-edit-translation.spec.ts: Original shipping name when no locale | same | MISSING | same | same |
| 84 | order-edit-translation.spec.ts: Translate shipping tax lines (fr-FR) | POST .../shipping-method | MISSING | same | Integrate translation module with order edit shipping tax rendering |
| 85 | order-edit-translation.spec.ts: Original tax description when no locale | same | MISSING | same | same |
| 86 | order-changes.spec.ts: Persist internal_note on order change | POST /admin/order-changes/:id {internal_note} | COVERED | native/admin/edits/30_orders.sql:542 (shop.api_order_actions_apply); p11_write_checks.blood p11_order_changes_apply | — |
| 87 | order-changes.spec.ts: Clear internal_note with null | POST /admin/order-changes/:id {internal_note:null} | COVERED | same; p11_write_checks.blood p11_order_changes_apply verifies null clearing | — |
| 88 | refund-reason.spec.ts: List refund reasons with count | GET /admin/refund-reasons | COVERED | native/admin/orders/10_reasons.sql (shop.api_get_refund_reasons); p11_write_checks.blood p11_refund_reasons_crud | — |
| 89 | refund-reason.spec.ts: Query filter | GET /admin/refund-reasons?q=1 | COVERED | same; p11_read_checks.blood p11_refund_reasons_query | — |
| 90 | refund-reason.spec.ts: Create refund reason | POST /admin/refund-reasons | COVERED | 10_reasons.sql (shop.api_post_refund_reasons); p11_write_checks.blood p11_refund_reasons_crud | — |
| 91 | refund-reason.spec.ts: Update refund reason | POST /admin/refund-reasons/:id | COVERED | 10_reasons.sql (shop.api_post_refund_reasons_one); p11_write_checks.blood p11_refund_reasons_crud | — |
| 92 | refund-reason.spec.ts: Fetch refund reason | GET /admin/refund-reasons/:id | COVERED | 10_reasons.sql (shop.api_get_refund_reasons_one); p11_write_checks.blood p11_refund_reasons_crud | — |
| 93 | refund-reason.spec.ts: Remove refund reason | DELETE /admin/refund-reasons/:id | COVERED | 10_reasons.sql (shop.api_delete_refund_reasons_one); p11_write_checks.blood verifies object=refund_reason, deleted=true | — |
| 94 | refund-reason.spec.ts: updateRefundReasonsWorkflow (not HTTP) | Workflow (no HTTP endpoint) | MISSING | No Blood-level workflow invocation; native SQL handles CRUD directly | Implement workflow-level empty-data short-circuit if needed |

## Summary

- **COVERED: 37** — Returns lifecycle (#1-4, #7-14), claims lifecycle (#22-26, #28, #32-34), exchanges lifecycle (#46-48), order edits lifecycle (#59-60, #65-67), order changes (#86-87), refund reasons (#88-93)
- **PARTIAL: 6** — Multi-batch receive (#5), claim outbound shipping auto-removal (#27), claim inbound shipping auto-removal (#29), exchange outbound shipping auto-removal (#49), exchange inbound shipping auto-removal (#50), exchange adjustment recalculation (#51)
- **MISSING: 51** — All translations (#15-21, #35-45, #54-58, #80-85 = 29), damage accumulation (#6), carry_over_promotions for claims (#30-31) and exchanges (#52-53) = 4, reservation/inventory management (#61-64) = 4, payment collection creation on edit (#68) = 1, promotion adjustment recalculation (#69-78) = 10, tax provider data (#79) = 1, workflow-only (#94) = 1
