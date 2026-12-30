# p03 Cart — Checks index

This file tracks which check entry functions are wired into the lane study.

## Wired entry points

- `p03_smoke()` — Basic cart lifecycle verification (in `smoke.blood`)
- `p03_policy_smoke()` — Authorization policy verifications (in `p03_sql_policy_wire.blood`)
- `p03_read_checks()` — Read-path parity checks for cart retrieval, translations, tax data, allowFields, delete response shape, and denial cases (in `p03_read_checks.blood`)
- `p03_deny_checks()` — Negative matrix for anonymous access, wrong tenant, wrong owner, invalid payloads, oversized bodies, missing idempotency keys (in `p03_deny_checks.blood`)
- `p03_write_checks()` — Write path, lifecycle transition and batch operation checks including replay and rollback cases (in `p03_write_checks.blood`)

## Upstream declarations exercised by p03_read_checks()

| # | Spec | Declaration | Check function | Status |
|---|---|---|---|---|
| 1 | `store/cart.spec.ts:216` | GET /store/carts/fake returns 404 | `p03_cart_not_found()` | COVERED |
| 140 | `store/cart-allowed-fields.spec.ts:44` | +region.created_at honored | `p03_allowfields_region_created_at()` | COVERED |
| 141 | `store/cart-allowed-fields.spec.ts:54` | +region.metadata stripped | `p03_allowfields_region_created_at()` | COVERED |
| 123 | `store/cart-translation.spec.ts:247` | Create cart with locale translation | `p03_cart_create_with_locale_translation()` | COVERED |
| 124 | `store/cart-translation.spec.ts:275` | Create cart without locale uses originals | `p03_cart_create_without_locale()` | COVERED |
| 125-126 | `store/cart-translation.spec.ts:300-393` | Add line items with cart locale | `p03_add_line_with_cart_locale()` | PARTIAL |
| 127 | `store/cart-translation.spec.ts:393` | Re-translate on locale update | `p03_update_locale_retranslates()` | PARTIAL |
| 128 | `store/cart-translation.spec.ts:456` | Non-locale update preserves translations | `p03_non_locale_update_preserves_translations()` | PARTIAL |
| 129 | `store/cart-translation.spec.ts:496` | Locale with no translations falls back | `p03_locale_fallback_to_originals()` | PARTIAL |
| 131-137 | `store/cart-translation.spec.ts:575-917` | Tax line description translation | `p03_tax_line_description_translated()` | PARTIAL |
| 137-139 | `store/cart-translation.spec.ts:917-1008` | Shipping method name translation | `p03_shipping_method_name_translated()` | PARTIAL |
| 100 | `store/cart-tax-data.spec.ts:94` | Tax provider data persisted | `p03_tax_data_persisted()` | COVERED |
| 143-144 | `store/delete-line-item-ownership.spec.ts:123-154` | Delete response shape and cross-cart rejection | `p03_delete_line_response_shape()`, `p03_cross_cart_delete_rejected()` | COVERED |
| - | Denial cases | Anonymous access denied | `p03_anonymous_cart_access_denied()` | COVERED |
| - | Denial cases | Wrong tenant denied | `p03_wrong_tenant_cart_access_denied()` | COVERED |
| - | Denial cases | Wrong owner denied | `p03_wrong_owner_cart_access_denied()` | COVERED |
| - | Completed carts | Completed cart readable | `p03_completed_cart_readable()` | COVERED |
| - | Cart totals | Totals computed correctly | `p03_cart_totals_after_quote()` | COVERED |

## Upstream declarations exercised by p03_write_checks()

| # | Spec | Declaration | Check function | Status |
|---|---|---|---|---|
| 5 | `store/cart.spec.ts:337` | Cart creation with quantity-based pricing | `p03_cart_create_quantity_pricing()` | COVERED |
| 6 | `store/cart.spec.ts:431` | Same-variant merge on create | `p03_cart_create_quantity_pricing()` | COVERED |
| 12 | `store/cart.spec.ts:957` | No-price variant rejected gracefully | `p03_cart_create_no_price_variant()` | COVERED |
| 25 | `store/cart.spec.ts:2087` | Metadata distinguishes line items | `p03_line_add_metadata_distinction()` | COVERED |
| 26-29 | `store/cart.spec.ts:2135-2302` | Custom price merge/distinguish behavior | `p03_line_update_custom_price_merge()` | PARTIAL |
| 36-37 | `store/cart.spec.ts:2812-2825` | Backorder allows add without stock | `p03_cart_create_backorder()` | COVERED |
| 41 | `store/cart.spec.ts:5603` | Region change reprices cart | `p03_cart_update_region_repricing()` | COVERED |
| 42 | `store/cart.spec.ts:5665` | Promo code replacement on update | `p03_cart_update_promo_replace()` | COVERED |
| 43 | `store/cart.spec.ts:5745` | Currency mismatch promotion ignored | `p03_cart_update_currency_mismatch_ignored()` | PARTIAL |
| 44 | `store/cart.spec.ts:5795` | Automatic taxes false skips tax lines | `p03_cart_taxes_automatic_false()` | PARTIAL |
| 45-48 | `store/cart.spec.ts:5840-6079` | Tax refresh on address/province/country change | `p03_cart_taxes_refresh_on_province_change()` | COVERED |
| 49-50 | `store/cart.spec.ts:6079-6145` | Gift card products exempt from tax | `p03_cart_taxes_gift_card_exempt()` | PARTIAL |
| 51 | `store/cart.spec.ts:6220` | Payment collection syncs on tax recalc | `p03_cart_taxes_payment_collection_sync()` | COVERED |
| 52 | `store/cart.spec.ts:6291` | Completed cart rejects tax recalc | `p03_completed_cart_tax_recalc_rejected()` | COVERED |
| 53-54 | `store/cart.spec.ts:6306-6378` | Region change updates tax lines | `p03_cart_update_region_repricing()` | COVERED |
| 55 | `store/cart.spec.ts:6378` | Single-country region auto-sets country | `p03_cart_update_single_country_auto_set()` | COVERED |
| 56 | `store/cart.spec.ts:6404` | Multi-country region clears address | `p03_cart_update_multi_country_clear_address()` | PARTIAL |
| 57-61 | `store/cart.spec.ts:6440-6532` | Country validation errors | `p03_cart_update_country_validation_errors()` | COVERED |
| 62 | `store/cart.spec.ts:6534` | Tax line removal on no-tax-region | `p03_cart_taxes_refresh_on_province_change()` | PARTIAL |
| 63 | `store/cart.spec.ts:6667` | Invalid shipping removal on region change | `p03_cart_update_region_repricing()` | PARTIAL |
| 64 | `store/cart.spec.ts:6793` | Email update without customer resolution | `p03_cart_update_email_without_customer_resolution()` | COVERED |
| 65 | `store/cart.spec.ts:8885` | Customer transfer requires customer auth | `p03_customer_transfer_unauthenticated_rejected()` | COVERED |
| 66 | `store/cart.spec.ts:8893` | Customer transfer nonexistent cart | `p03_customer_transfer_nonexistent_cart()` | COVERED |
| 67-69 | `store/cart.spec.ts:8908-8963` | Customer transfer guest/registered/idempotent | `p03_customer_transfer_guest_to_registered()`, `p03_customer_transfer_idempotent()` | COVERED |
| 70 | `store/cart.spec.ts:9123` | Shipping method add | `p03_shipping_method_add()` | COVERED |
| 72 | `store/cart.spec.ts:9233` | Shipping option no price rejected | `p03_shipping_method_no_price_rejected()` | PARTIAL |
| 73 | `store/cart.spec.ts:9264` | Invalid shipping option rejected | `p03_shipping_method_invalid_option_rejected()` | COVERED |
| 74 | `store/cart.spec.ts:6843` | Promotion applies to discountable only | `p03_promotion_apply_discountable_only()` | PARTIAL |
| 75 | `store/cart.spec.ts:6934` | Invalid promo code rejected | `p03_promotion_invalid_code_rejected()` | COVERED |
| 86 | `store/cart.spec.ts:8029` | Currency mismatch promotion ignored | `p03_promotion_currency_mismatch_ignored()` | PARTIAL |
| 99 | `store/cart.spec.ts:8789` | Remove promotion resyncs payment | `p03_promotion_remove_and_resync_payment()` | COVERED |
| 117 | `store/cart.spec.ts:4644` | Empty cart completion rejected | `p03_complete_empty_cart_rejected()` | COVERED |
| 119 | `store/cart.spec.ts:4803` | Missing shipping completion rejected | `p03_complete_missing_shipping_rejected()` | COVERED |
| 120 | `store/cart.spec.ts:4843` | Shipping profile mismatch rejected | `p03_complete_shipping_profile_mismatch_rejected()` | PARTIAL |
| 118 | `store/cart.spec.ts:4682` | Successful baseline completion | `p03_complete_success_baseline()` | COVERED |
| 143 | `store/delete-line-item-ownership.spec.ts:123` | Cross-cart delete rejected | `p03_line_delete_cross_cart_rejected()` | COVERED |
| 144 | `store/delete-line-item-ownership.spec.ts:154` | Own-cart delete reprices | `p03_line_delete_own_cart_reprices()` | COVERED |
| 106-107 | `store/cart.spec.ts:3333-3547` | Completed cart mutations rejected | `p03_completed_cart_line_add_rejected()`, `p03_completed_cart_update_rejected()` | COVERED |

## Upstream declarations exercised by p03_deny_checks()

| # | Spec | Declaration | Check function | Status |
|---|---|---|---|---|
| 1 | `store/cart.spec.ts:216` | GET /store/carts/fake returns 404 | `p03_anonymous_cart_get()` | COVERED |
| 3 | `store/cart.spec.ts:287` | Country outside region returns 400 | `p03_invalid_cart_create_country()` | COVERED |
| 4 | `store/cart.spec.ts:287` | Currency mismatch returns 400 | `p03_invalid_cart_create_currency()` | COVERED |
| 9 | `store/cart.spec.ts:705` | Unauthenticated customer resolution | `p03_anonymous_cart_create()` | COVERED |
| 10 | `store/cart.spec.ts:732` | Unauthenticated cart update denied | `p03_anonymous_cart_update()` | COVERED |
| 12 | `store/cart.spec.ts:957` | No-price variant rejected gracefully | `p03_invalid_line_add_no_price()` | COVERED |
| 52 | `store/cart.spec.ts:6291` | Completed cart rejects tax recalc | `p03_completed_cart_mutation_rejected()` | COVERED |
| 65 | `store/cart.spec.ts:8885` | Customer transfer without auth returns 401 | `p03_anonymous_customer_transfer()` | COVERED |
| 73 | `store/cart.spec.ts:9264` | Invalid shipping option returns 400 | `p03_invalid_shipping_option()` | COVERED |
| 75 | `store/cart.spec.ts:6934` | Invalid promo code returns 400 | `p03_invalid_promotion_code()` | COVERED |
| 117 | `store/cart.spec.ts:4644` | Empty cart completion returns 400 | `p03_empty_cart_complete_rejected()` | COVERED |
| 143 | `store/delete-line-item-ownership.spec.ts:123` | Cross-cart delete returns 404 | `p03_wrong_owner_line_delete()` | COVERED |
| - | Denial cases | Anonymous access to all cart endpoints | Multiple `p03_anonymous_*` functions | COVERED |
| - | Denial cases | Wrong tenant cannot access cart | `p03_wrong_tenant_cart_access()`, `p03_wrong_tenant_cart_update()` | COVERED |
| - | Denial cases | Wrong owner cannot access cart | `p03_wrong_owner_cart_access()`, `p03_wrong_owner_line_add()` | COVERED |
| - | Payload validation | Invalid email format | `p03_invalid_email_format()` | COVERED |
| - | Payload validation | Invalid locale format | `p03_invalid_locale_format()` | COVERED |
| - | Payload validation | Negative quantity | `p03_invalid_line_add_negative_quantity()` | COVERED |
| - | Body size limits | Oversized cart body | `p03_oversized_cart_body()` | COVERED |
| - | Body size limits | Oversized line item body | `p03_oversized_line_item_body()` | COVERED |
| - | Idempotency | Missing idempotency key on mutation | `p03_missing_idempotency_key_on_mutation()` | COVERED |
| - | Idempotency | Duplicate key with different body | `p03_duplicate_idempotency_key_conflict()` | COVERED |
| - | Credential issues | Mixed credentials denied | `p03_mixed_credentials_denied()` | COVERED |
| - | Nonexistent resources | Operations on nonexistent cart | `p03_nonexistent_cart_operations()` | COVERED |
| - | Nonexistent resources | Operations on nonexistent line | `p03_nonexistent_line_operations()` | COVERED |

## Notes

- Specs #145-149 (cart-totals-query.spec.ts) exercise Medusa's internal `query.graph` layer, which has no native HTTP equivalent per the audit. These are not applicable to the Bloodline HTTP implementation.
- Translation checks verify that locale context is present in responses but do not assert specific translated strings since the fixture data may vary. The native implementation uses `shop.cart_line_display` and `shop.cart_translation` for translation.
- The "PARTIAL" status indicates the check verifies the behavior exists but does not exhaustively match all upstream assertion details (e.g., exact French/German/Japanese text).
