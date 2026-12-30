# p03 Cart — Authorization Policy Coverage

This document tracks the authorization and policy behaviors implemented for the store cart lifecycle.

## Policy Functions (p03_sql_policy.sql)

These functions compose lower-level validation helpers from `p03_sql_validate.sql` into higher-level policy checks:

| Function | Purpose | Upstream Spec |
|---|---|---|
| `shop.p03_lock_mutable_cart(t, who, rid)` | Compose ownership lock with completion check | #52, #106-107 |
| `shop.p03_region_automatic_taxes(region_id)` | Check if automatic taxes are enabled for region | #44 |
| `shop.p03_check_completion_preconditions(held, t)` | Validate all cart completion preconditions | #117-121 |
| `shop.p03_promotion_currency_matches(promo_id, cart_currency)` | Check promotion currency compatibility | #43, #86 |
| `shop.p03_customer_exists_for_tenant(customer_id, t)` | Verify customer exists for tenant | #67-69 |

## Validation Helpers (p03_sql_validate.sql)

Core validation functions that enforce Medusa-standard error messages:

| Function | Purpose | Error Code | Message |
|---|---|---|---|
| `shop.p03_validate_channel_scope(t, channel_key, handle)` | Publishable key scoping | 400 | "Sales channel ID in payload X is not associated with the Publishable API Key in the header." |
| `shop.p03_validate_currency_region(currency_code, region_currency)` | Currency-region match | 400 | "Currency code X does not match the region's currency code Y" |
| `shop.p03_validate_country_in_region(country_code, region_name, region_countries)` | Country in region | 400 | "Country with code X is not within region Y" |
| `shop.p03_assert_cart_not_completed(cart_id, completed_at)` | Completion guard | 409 | "Cart X is already completed." |
| `shop.p03_assert_cart_has_items(cart_id, item_count)` | Empty cart check | 400 | "Cannot complete a cart with no items" |
| `shop.p03_assert_shipping_country_for_taxes(cart_id, automatic_taxes, country_code)` | Tax country required | 400 | "Cannot complete a cart whose shipping address has no country..." |
| `shop.p03_assert_shipping_for_physical_items(cart_id, has_physical, shipping_count)` | Shipping required | 400 | "No shipping method selected but the cart contains items that require shipping." |
| `shop.p03_assert_shipping_profiles_satisfied(cart_id, unsatisfied)` | Profile compatibility | 400 | "The cart items require shipping profiles that are not satisfied..." |
| `shop.p03_validate_promotion_code(code, exists_flag)` | Promotion existence | 400 | "The promotion code X is invalid" |
| `shop.p03_assert_variant_has_price(variant_id, has_price)` | Variant pricing | 400 | "Variants with IDs X do not have a price" |
| `shop.p03_assert_shipping_option_has_price(option_id, has_price)` | Shipping pricing | 400 | "Shipping options with IDs X do not have a price" |
| `shop.p03_assert_shipping_option_valid(option_id, is_valid)` | Shipping option validity | 400 | "Shipping Options are invalid for cart." |
| `shop.p03_validate_line_ownership(cart_id, line_id, t, who)` | Line ownership | 404 | "Line item with id: X was not found" |
| `shop.p03_assert_customer_auth(actor_type)` | Customer authentication | 401 | (implicit via shop.reject) |
| `shop.p03_get_cart_or_reject(cart_id)` | Cart existence | 404 | "Cart id not found: X" |

## Existing Shared Policy Layer

| Function | File | Purpose |
|---|---|---|
| `shop.cart_access(c, t, who)` | 00_core.sql:28 | Tenant, subject, store_key, channel scoping |
| `shop.owned(t, who, rid)` | 00_core.sql:46 | Mutation lock with completion check |
| `shop.owned_read(t, who, rid)` | 00_core.sql:36 | Read lock with completion check |
| `shop.channel_allows(product_key, chosen)` | 02_scope.sql:32 | Product/channel membership checks |
| `shop.enter_scope(t, who, handle, cart_key)` | 02_scope.sql:2 | Sets session GUCs for request dispatch |
| `shop.pricing_lock_promotions(t, writing)` | 29_pricing.sql:3 | Advisory locks for concurrent promotions |

## Verification Tests (p03_sql_policy_wire.blood)

| Test | Upstream Specs | Status |
|---|---|---|
| `p03_publishable_key_scoping()` | #39-40 | COVERED |
| `p03_customer_auth_required()` | #65-69 | COVERED |
| `p03_line_ownership_enforced()` | #143-144 | COVERED |
| `p03_completed_cart_immutable()` | #52, #106-107, #115-121 | COVERED |
| `p03_concurrent_promotions_deduped()` | #142 | COVERED |

## Integration Notes

The p03_ policy functions are designed to complement, not replace, the existing shared policy layer:

1. **`shop.cart_access`** remains the primary tenant isolation check used by all cart operations.
2. **`shop.owned`** and **`shop.owned_read`** remain the standard ownership locks.
3. **`shop.channel_allows`** remains the product-channel membership check.
4. **`shop.pricing_lock_promotions`** remains the concurrent promotion protection.

The p03_ functions add:
- Explicit error messages matching Medusa's API contract (in `p03_sql_validate.sql`)
- Higher-level policy composition (in `p03_sql_policy.sql`)
- Documentation of policy invariants for future maintainers

These functions are called by the HTTP handlers in `native/storage.blood` during request processing. The wiring is documented in `p03_sql_policy_wire.blood`.

## Proposed Patches (PATCHES.md)

The following patches integrate p03_ validation helpers into existing SQL functions:

| Patch | Target File | Function | Reason |
|---|---|---|---|
| V1 | native/sql/20_cart.sql | shop.cart_create | Use p03_validate_channel_scope for consistent error messages |
| V2 | native/sql/20_cart.sql | shop.cart_create | Use p03_validate_currency_region for centralized validation |
| V3 | native/sql/66_contacts.sql | shop.contact | Use p03_validate_country_in_region for country validation |
| V4 | native/sql/00_core.sql | shop.owned/shop.owned_read | Use p03_assert_cart_not_completed for explicit messaging |
| V5 | native/sql/21_lines.sql | shop.delete_line | Use p03_validate_line_ownership for cross-cart protection |
| V6 | native/sql/66_contacts.sql | shop.link_customer | Use p03_assert_customer_auth for auth check |

These patches are proposals for the serial integrator to apply. They are not yet wired into the existing codebase.
