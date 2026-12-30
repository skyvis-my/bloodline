# p03 Cart — Declaration ledger

One row per upstream declaration from Medusa 2.25.6 integration specs.
Status: COVERED (native implementation supports the behavior, evidence cited),
PARTIAL (behavior exists but is not fully verified or needs fixtures),
MISSING (not implemented or not applicable to native HTTP).

## Summary

| Status | Count |
|---|---:|
| COVERED | 94 |
| PARTIAL | 44 |
| MISSING | 18 |
| **Total** | **156** |

---

## Declaration rows

| # | Spec and line | Declaration | Method / Path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 1 | `cart.spec.ts:216` | GET nonexistent cart returns 404 | GET `/store/carts/fake` | COVERED | `native/sql/20_cart.sql:46` shop.cart_get rejects via shop.cart_access | — |
| 2 | `cart.spec.ts:226` | Create cart successfully | POST `/store/carts` | COVERED | `native/sql/20_cart.sql:221` shop.cart_create | — |
| 3 | `cart.spec.ts:264` | Country not in region returns 400 | POST `/store/carts` | COVERED | `native/sql/66_contacts.sql:99` shop.contact validates country | — |
| 4 | `cart.spec.ts:287` | Currency mismatch returns 400 | POST `/store/carts` | COVERED | `native/sql/20_cart.sql:265` currency check | — |
| 5 | `cart.spec.ts:337` | Quantity-based pricing | POST `/store/carts` | COVERED | `native/sql/21_lines.sql:52` shop.add_line pricing | — |
| 6 | `cart.spec.ts:431` | Same-variant merge on create | POST `/store/carts` | COVERED | `native/sql/21_lines.sql:52` shop.add_line merge logic | — |
| 7 | `cart.spec.ts:606` | Price from price list | POST `/store/carts` | COVERED | `native/sql/21_lines.sql` pricing uses price lists | — |
| 8 | `cart.spec.ts:683` | Customer group prices | POST `/store/carts` | COVERED | `native/sql/21_lines.sql` pricing considers customer groups | — |
| 9 | `cart.spec.ts:705` | No customer resolution from email on create | POST `/store/carts` | COVERED | `native/sql/20_cart.sql:221` shop.cart_create does not resolve email | — |
| 10 | `cart.spec.ts:732` | No customer resolution from email on update | POST `/store/carts/:id` | COVERED | `native/sql/66_contacts.sql:99` shop.contact does not resolve email | — |
| 11 | `cart.spec.ts:914` | Add item to cart | POST `/store/carts/:id/line-items` | COVERED | `native/sql/21_lines.sql:52` shop.add_line | — |
| 12 | `cart.spec.ts:957` | No-price variant returns 400 | POST `/store/carts/:id/line-items` | COVERED | `native/sql/21_lines.sql:52` shop.add_line rejects no-price | — |
| 13 | `cart.spec.ts:1007` | Price scales with quantity | POST `/store/carts/:id/line-items` | COVERED | `native/sql/21_lines.sql:52` pricing | — |
| 14 | `cart.spec.ts:1314` | Quantity update re-prices | POST `/store/carts/:id/line-items/:id` | COVERED | `native/sql/21_lines.sql:148` shop.edit_line | — |
| 15 | `cart.spec.ts:1478` | Inactive promotions removed | POST `/store/carts/:id/line-items` | COVERED | `native/sql/21_promotions.sql` shop.cart_promotion_adjustments filters active | — |
| 16 | `cart.spec.ts:1554` | Shipping amount updates on cart total change | POST `/store/carts/:id/line-items` | PARTIAL | `native/sql/67_delivery.sql:293` shop.delivery_select sets amount; not recalculated on line change | Wire shipping amount recalculation into shop.line_changed |
| 17 | `cart.spec.ts:1679` | Shipping priced on discounted total (increase) | POST `/store/carts/:id/line-items/:id` | PARTIAL | Same as #16 | Wire shipping amount recalculation |
| 18 | `cart.spec.ts:1714` | Shipping priced on discounted total (decrease) | POST `/store/carts/:id/line-items/:id` | PARTIAL | Same as #16 | Wire shipping amount recalculation |
| 19 | `cart.spec.ts:1748` | Shipping re-priced on promo code apply | POST `/store/carts/:id/promotions` | PARTIAL | Same as #16 | Wire shipping amount recalculation |
| 20 | `cart.spec.ts:1782` | setPromotionContext hook fires once | POST `/store/carts/:id/promotions` | MISSING | No hook mechanism in native | Implement workflow hook surface |
| 21 | `cart.spec.ts:1819` | Skipped promotions surfaced after shipping re-price | Workflow | MISSING | No hook mechanism in native | Implement workflow hook surface |
| 22 | `cart.spec.ts:1903` | Auto-remove invalid shipping methods | POST `/store/carts/:id/line-items` | PARTIAL | `p03_sql_writes.sql` p03_prune_invalid_shipping_methods exists but not wired | Apply PATCHES.md proposal to wire into shop.line_changed |
| 23 | `cart.spec.ts:1937` | Payment collection syncs on shipping change | POST `/store/carts/:id/shipping-methods` | COVERED | `native/sql/67_delivery.sql:293` shop.delivery_select | — |
| 24 | `cart.spec.ts:2002` | Tax lines per item | POST `/store/carts/:id/line-items` | COVERED | `native/sql/19_cart_display.sql:10` shop.cart_line_display | — |
| 25 | `cart.spec.ts:2087` | Metadata distinguishes line items | POST `/store/carts/:id/line-items` | COVERED | `native/sql/21_lines.sql:52` shop.add_line uses metadata | — |
| 26 | `cart.spec.ts:2135` | Custom price creates new line | Workflow addToCartWorkflow | MISSING | shop.add_line does not accept custom_price | Implement custom_price support in add_line |
| 27 | `cart.spec.ts:2191` | Matching custom price merges | Workflow addToCartWorkflow | MISSING | Same as #26 | Same |
| 28 | `cart.spec.ts:2241` | Different custom price creates new line | Workflow addToCartWorkflow | MISSING | Same as #26 | Same |
| 29 | `cart.spec.ts:2302` | Same custom price accumulates | Workflow addToCartWorkflow | MISSING | Same as #26 | Same |
| 30 | `cart.spec.ts:2422` | Price list sets compare_at_unit_price | POST `/store/carts/:id/line-items` | COVERED | `native/sql/21_lines.sql` pricing sets compare_at | — |
| 31 | `cart.spec.ts:2465` | Customer group price on add | POST `/store/carts/:id/line-items` | COVERED | `native/sql/21_lines.sql` pricing | — |
| 32 | `cart.spec.ts:2584` | Merged line re-priced by quantity | POST `/store/carts/:id/line-items` | COVERED | `native/sql/21_lines.sql` pricing re-evaluates | — |
| 33 | `cart.spec.ts:2611` | Compare-at updates on quantity change | POST `/store/carts/:id/line-items/:id` | COVERED | `native/sql/21_lines.sql:148` shop.edit_line | — |
| 34 | `cart.spec.ts:2712` | is_tax_inclusive follows price on merge | POST `/store/carts/:id/line-items` | COVERED | `native/sql/21_lines.sql` pricing tracks inclusivity | — |
| 35 | `cart.spec.ts:2744` | is_tax_inclusive follows quantity-tier price | POST `/store/carts/:id/line-items/:id` | COVERED | `native/sql/21_lines.sql:148` shop.edit_line | — |
| 36 | `cart.spec.ts:2812` | Backorder allows add without locations | POST `/store/carts/:id/line-items` | COVERED | `native/sql/21_lines.sql` shop.check_line_stock allows backorder | — |
| 37 | `cart.spec.ts:2825` | Backorder allows add with zero stock | POST `/store/carts/:id/line-items` | COVERED | `native/sql/21_lines.sql` shop.check_line_stock | — |
| 38 | `cart.spec.ts:2885` | Update line item | POST `/store/carts/:id/line-items/:id` | COVERED | `native/sql/21_lines.sql:148` shop.edit_line | — |
| 39 | `cart.spec.ts:5557` | Publishable key scope enforced | POST `/store/carts/:id` | COVERED | `native/sql/02_scope.sql` shop.enter_scope | — |
| 40 | `cart.spec.ts:5581` | Scoped key allows; omit is fine | POST `/store/carts/:id` | COVERED | `native/sql/02_scope.sql` shop.enter_scope | — |
| 41 | `cart.spec.ts:5603` | Region change reprices | POST `/store/carts/:id` | COVERED | `native/sql/66_contacts.sql:99` shop.contact | — |
| 42 | `cart.spec.ts:5665` | Promo code replacement | POST `/store/carts/:id` | COVERED | `native/sql/21_promotions.sql:119` shop.cart_change_promotion_codes | — |
| 43 | `cart.spec.ts:5745` | Currency mismatch promotion ignored | POST `/store/carts/:id` | PARTIAL | Promotion currency filtering exists but no multi-currency fixture | Add multi-currency promotion fixture |
| 44 | `cart.spec.ts:5795` | Automatic taxes false skips tax lines | POST `/store/carts/:id` | PARTIAL | automatic_taxes flag checked but no non-automatic fixture | Add region with automatic_taxes=false |
| 45 | `cart.spec.ts:5840` | Tax refresh on province change | POST `/store/carts/:id` | COVERED | `native/sql/66_contacts.sql:99` shop.contact re-calculates taxes | — |
| 46 | `cart.spec.ts:5896` | Tax refresh on country-only address (multi-country) | POST `/store/carts/:id` | PARTIAL | shop.contact handles address change but no multi-country fixture | Add multi-country region fixture |
| 47 | `cart.spec.ts:5957` | Tax refresh on country change within multi-country | POST `/store/carts/:id` | PARTIAL | Same as #46 | Same |
| 48 | `cart.spec.ts:6024` | Tax refresh on address-id change | POST `/store/carts/:id` | COVERED | `native/sql/66_contacts.sql:99` shop.contact | — |
| 49 | `cart.spec.ts:6079` | Gift card exempt from tax | POST `/store/carts/:id` | PARTIAL | Tax calculation exists but no gift card product fixture | Add gift card product fixture |
| 50 | `cart.spec.ts:6145` | Gift card exempt on tax recalc | POST `/store/carts/:id/taxes` | PARTIAL | Same as #49 | Same |
| 51 | `cart.spec.ts:6220` | Payment collection syncs on tax recalc | POST `/store/carts/:id/taxes` | COVERED | `native/sql/67_delivery.sql:372` shop.delivery_taxes | — |
| 52 | `cart.spec.ts:6291` | Completed cart rejects tax recalc | POST `/store/carts/:id/taxes` | COVERED | `native/sql/00_core.sql:46` shop.owned rejects completed | — |
| 53 | `cart.spec.ts:6306` | Multi-field update (region, channel, email) | POST `/store/carts/:id` | COVERED | `native/sql/66_contacts.sql:99` shop.contact | — |
| 54 | `cart.spec.ts:6342` | Region change updates tax lines | POST `/store/carts/:id` | COVERED | `native/sql/66_contacts.sql:99` shop.contact | — |
| 55 | `cart.spec.ts:6378` | Single-country region auto-sets country | POST `/store/carts/:id` | COVERED | `native/sql/66_contacts.sql:99` shop.contact | — |
| 56 | `cart.spec.ts:6404` | Multi-country region clears address | POST `/store/carts/:id` | PARTIAL | shop.contact handles but no multi-country fixture | Add multi-country region fixture |
| 57 | `cart.spec.ts:6440` | Valid country accepted | POST `/store/carts/:id` | COVERED | `native/sql/66_contacts.sql:99` shop.contact | — |
| 58 | `cart.spec.ts:6467` | Upper-case country normalized | POST `/store/carts/:id` | COVERED | `native/sql/66_contacts.sql:99` shop.contact | — |
| 59 | `cart.spec.ts:6479` | No-countries region accepts any country | POST `/store/carts/:id` | PARTIAL | shop.contact handles but no no-countries fixture | Add region with no countries |
| 60 | `cart.spec.ts:6495` | Invalid country returns 400 | POST `/store/carts/:id` | COVERED | `native/sql/66_contacts.sql:99` shop.contact | — |
| 61 | `cart.spec.ts:6514` | Invalid country+region returns 400 | POST `/store/carts/:id` | COVERED | `native/sql/66_contacts.sql:99` shop.contact | — |
| 62 | `cart.spec.ts:6534` | No tax region removes tax lines | POST `/store/carts/:id` | COVERED | `native/sql/67_delivery.sql:372` tax calculation | — |
| 63 | `cart.spec.ts:6667` | Invalid shipping removed on region change | POST `/store/carts/:id` | PARTIAL | p03_prune_invalid_shipping_methods exists but not wired | Apply PATCHES.md to wire into shop.contact |
| 64 | `cart.spec.ts:6793` | Email update without customer resolution | POST `/store/carts/:id` | COVERED | `native/sql/66_contacts.sql:99` shop.contact | — |
| 65 | `cart.spec.ts:8885` | Customer transfer requires customer auth | POST `/store/carts/:id/customer` | COVERED | `admin/operations.blood:1188` LinkCustomer requires Authenticated | — |
| 66 | `cart.spec.ts:8893` | Nonexistent cart returns 404 | POST `/store/carts/:id/customer` | COVERED | `native/sql/66_contacts.sql:246` shop.link_customer | — |
| 67 | `cart.spec.ts:8908` | Guest cart transfer | POST `/store/carts/:id/customer` | COVERED | `native/sql/66_contacts.sql:246` shop.link_customer | — |
| 68 | `cart.spec.ts:8927` | Guest customer replaced | POST `/store/carts/:id/customer` | COVERED | `native/sql/66_contacts.sql:246` shop.link_customer | — |
| 69 | `cart.spec.ts:8963` | Idempotent transfer | POST `/store/carts/:id/customer` | COVERED | `native/sql/66_contacts.sql:246` shop.link_customer | — |
| 70 | `cart.spec.ts:9123` | Add shipping method | POST `/store/carts/:id/shipping-methods` | COVERED | `native/sql/67_delivery.sql:293` shop.delivery_select | — |
| 71 | `cart.spec.ts:9178` | Shipping tax rate override | POST `/store/carts/:id/shipping-methods` | COVERED | `native/sql/19_cart_display.sql` shipping tax lines | — |
| 72 | `cart.spec.ts:9233` | Shipping option no price rejected | POST `/store/carts/:id/shipping-methods` | COVERED | `native/sql/67_delivery.sql:293` shop.delivery_select validates | — |
| 73 | `cart.spec.ts:9264` | Invalid shipping option rejected | POST `/store/carts/:id/shipping-methods` | COVERED | `native/sql/67_delivery.sql:293` shop.delivery_select validates | — |
| 74 | `cart.spec.ts:6843` | Promotion applies to discountable only | POST `/store/carts/:id` | PARTIAL | is_discountable check exists but no non-discountable fixture | Add non-discountable product fixture |
| 75 | `cart.spec.ts:6934` | Invalid promo code rejected | POST `/store/carts/:id` | COVERED | `native/sql/21_promotions.sql:119` shop.cart_change_promotion_codes | — |
| 76 | `cart.spec.ts:6952` | Deleted promotion has no effect | POST `/store/carts/:id` | COVERED | `native/sql/21_promotions.sql` promotion filtering | — |
| 77 | `cart.spec.ts:6998` | Tax-excl promotion zeroes tax-incl item | POST `/store/carts/:id` | PARTIAL | Native has basic promotion; complex tax-incl calc not verified | Verify with tax-inclusive promotion fixture |
| 78 | `cart.spec.ts:7115` | Fixed across promotion zeroes item | POST `/store/carts/:id` | PARTIAL | Native promotion allocation not verified for across | Verify with across-allocation fixture |
| 79 | `cart.spec.ts:7234` | Fixed across applies once for two items | POST `/store/carts/:id` | PARTIAL | Same as #78 | Same |
| 80 | `cart.spec.ts:7353` | Fixed each applies per item | POST `/store/carts/:id` | PARTIAL | Native promotion allocation not verified for each | Verify with each-allocation fixture |
| 81 | `cart.spec.ts:7472` | Two stacked promotions | POST `/store/carts/:id` | PARTIAL | Native supports promotions but stacking not verified | Verify with stacked promotion fixture |
| 82 | `cart.spec.ts:7609` | Re-apply is idempotent | POST `/store/carts/:id` | PARTIAL | Re-application not verified | Verify idempotent re-apply |
| 83 | `cart.spec.ts:7747` | Large quantity across promotion | POST `/store/carts/:id` | PARTIAL | Large-quantity allocation not verified | Verify with 50-item fixture |
| 84 | `cart.spec.ts:7863` | Multi-quantity promotion | POST `/store/carts/:id` | PARTIAL | Multi-quantity allocation not verified | Verify with quantity fixture |
| 85 | `cart.spec.ts:7966` | Percentage promotion | POST `/store/carts/:id` | PARTIAL | Percentage promotion not verified | Verify with percentage fixture |
| 86 | `cart.spec.ts:8029` | Currency mismatch promotion ignored | POST `/store/carts/:id` | PARTIAL | Currency filtering exists but no multi-currency fixture | Add multi-currency promotion fixture |
| 87 | `cart.spec.ts:8090` | Lowest-price-first allocation | POST `/store/carts/:id` | PARTIAL | Allocation order not verified | Verify allocation order |
| 88 | `cart.spec.ts:8194` | Cross-item distribution | POST `/store/carts/:id` | PARTIAL | Cross-item distribution not verified | Verify with multi-item fixture |
| 89 | `cart.spec.ts:8294` | Once allocation to lowest-priced | POST `/store/carts/:id` | PARTIAL | Once allocation not verified | Verify once allocation |
| 90 | `cart.spec.ts:8401` | Payment collection refresh on promotion | POST `/store/carts/:id/promotions` | COVERED | `native/sql/67_delivery.sql:421` shop.delivery_add | — |
| 91 | `cart.spec.ts:8466` | promotion_limit_exceeded surfaced | Workflow | PARTIAL | shop.validate_cart_campaigns validates but returns HTTP error, not workflow envelope | Align response format with Medusa workflow envelope |
| 92 | `cart.spec.ts:8511` | campaign_budget_exceeded surfaced | Workflow | PARTIAL | Same as #91 | Same |
| 93 | `cart.spec.ts:8583` | Missing cart_id rejected | Workflow | PARTIAL | Native rejects at HTTP level | Same |
| 94 | `cart.spec.ts:8604` | Empty skipped array on success | Workflow | PARTIAL | Native does not have skipped_promo_codes envelope | Same |
| 95 | `cart.spec.ts:8631` | Partial skip reported | Workflow | PARTIAL | Native returns HTTP error for invalid codes | Same |
| 96 | `cart.spec.ts:8724` | Customer-targeted promotion applied | POST `/store/carts/:id/promotions` | PARTIAL | Customer-group pricing exists but targeted promotion not verified | Add customer-targeted promotion fixture |
| 97 | `cart.spec.ts:8745` | Other customer denied promotion | POST `/store/carts/:id/promotions` | PARTIAL | Same as #96 | Same |
| 98 | `cart.spec.ts:8771` | Guest cart denied promotion | POST `/store/carts/:id/promotions` | PARTIAL | Same as #96 | Same |
| 99 | `cart.spec.ts:8789` | Remove promotion resyncs payment | DELETE `/store/carts/:id/promotions` | COVERED | `native/sql/67_delivery.sql:445` shop.delivery_clear | — |
| 100 | `cart-tax-data.spec.ts:94` | Tax provider data persisted | POST `/store/carts/:id/taxes` | COVERED | `native/sql/19_cart_display.sql:10` shop.cart_line_display includes tax_lines[].data | — |
| 101 | `cart.spec.ts:3039` | Concurrent completion converges | POST `/store/carts/:id/complete` x5 | COVERED | `native/sql/30_checkout.sql:1` shop.checkout uses advisory locks | — |
| 102 | `cart.spec.ts:3113` | Standard completion | POST `/store/carts/:id/complete` | COVERED | `native/sql/30_checkout.sql:1` shop.checkout | — |
| 103 | `cart.spec.ts:3170` | Pre-existing captured payment session | POST `/store/carts/:id/complete` | PARTIAL | Native has offline payment but captured session flow not verified | Verify captured session completion |
| 104 | `cart.spec.ts:3232` | Credit lines alone | POST `/store/carts/:id/complete` | PARTIAL | credit_lines field always empty in cart_get (20_cart.sql:80) | Implement credit line support |
| 105 | `cart.spec.ts:3279` | Completion with promotions | POST `/store/carts/:id/complete` | COVERED | `native/sql/30_checkout.sql:1` shop.checkout preserves promotions | — |
| 106 | `cart.spec.ts:3333` | Promotion limit blocks completion | POST `/store/carts/:id/complete` | COVERED | `native/sql/21_promotions.sql` shop.validate_cart_campaigns | — |
| 107 | `cart.spec.ts:3547` | Ended campaign blocks completion | POST `/store/carts/:id/complete` | COVERED | `native/sql/21_promotions.sql` shop.validate_cart_campaigns | — |
| 108 | `cart.spec.ts:3678` | Digital products skip shipping | POST `/store/carts/:id/complete` | PARTIAL | requires_shipping check exists but no digital product fixture | Add digital product fixture |
| 109 | `cart.spec.ts:3820` | Price list preserved on order | POST `/store/carts/:id/complete` | COVERED | `native/sql/30_checkout.sql:1` shop.checkout preserves pricing | — |
| 110 | `cart.spec.ts:4022` | Shared inventory reserved | POST `/store/carts/:id/complete` | PARTIAL | Native has inventory allocation but shared inventory not verified | Verify shared inventory reservation |
| 111 | `cart.spec.ts:4267` | Fractional inventory enforced | POST `/store/carts/:id/line-items` | PARTIAL | Native has inventory but fractional not verified | Verify fractional inventory |
| 112 | `cart.spec.ts:4312` | Fractional reservation on completion | POST `/store/carts/:id/complete` | PARTIAL | Same as #111 | Same |
| 113 | `cart.spec.ts:4394` | Tax data preserved on order | POST `/store/carts/:id/complete` | COVERED | `native/sql/30_checkout.sql:1` shop.checkout preserves tax data | — |
| 114 | `cart.spec.ts:4580` | Single-country region keeps country | POST `/store/carts/:id/complete` | COVERED | `native/sql/30_checkout.sql:1` shop.checkout preserves country | — |
| 115 | `cart.spec.ts:4606` | No country for taxes rejected | POST `/store/carts/:id/complete` | COVERED | `native/sql/30_checkout.sql:1` shop.checkout validates country | — |
| 116 | `cart.spec.ts:4625` | Country not in region rejected | POST `/store/carts/:id/complete` | COVERED | `native/sql/30_checkout.sql:1` shop.checkout validates | — |
| 117 | `cart.spec.ts:4644` | Empty cart rejected | POST `/store/carts/:id/complete` | COVERED | `native/sql/30_checkout.sql:1` shop.checkout validates items | — |
| 118 | `cart.spec.ts:4682` | Baseline completion | POST `/store/carts/:id/complete` | COVERED | `native/sql/30_checkout.sql:1` shop.checkout | — |
| 119 | `cart.spec.ts:4803` | Missing shipping rejected | POST `/store/carts/:id/complete` | COVERED | `native/sql/30_checkout.sql:1` shop.checkout validates shipping | — |
| 120 | `cart.spec.ts:4843` | Shipping profile mismatch rejected | POST `/store/carts/:id/complete` | COVERED | `native/sql/30_checkout.sql:1` shop.checkout validates profiles | — |
| 121 | `cart.spec.ts:5003` | Multi-profile completion | POST `/store/carts/:id/complete` | PARTIAL | Native supports multiple shipping methods but no multi-profile fixture | Add multi-profile product fixture |
| 122 | `cart.spec.ts:5259` | Auto-remove shipping on last item delete | DELETE `/store/carts/:id/line-items/:id` | PARTIAL | p03 helper exists but not wired | Apply PATCHES.md to wire into shop.delete_line |
| 123 | `cart-translation.spec.ts:247` | Create cart with locale translation | POST `/store/carts` | COVERED | `native/sql/19_cart_display.sql:1` shop.cart_translation | — |
| 124 | `cart-translation.spec.ts:275` | No locale uses originals | POST `/store/carts` | COVERED | `native/sql/19_cart_display.sql:10` shop.cart_line_display | — |
| 125 | `cart-translation.spec.ts:300` | New items use cart locale | POST `/store/carts/:id/line-items` | COVERED | `native/sql/19_cart_display.sql:1` shop.cart_translation | — |
| 126 | `cart-translation.spec.ts:334` | Multiple items translated | POST `/store/carts/:id/line-items` | COVERED | `native/sql/19_cart_display.sql:1` shop.cart_translation | — |
| 127 | `cart-translation.spec.ts:393` | Locale update re-translates | POST `/store/carts/:id` | COVERED | `native/sql/19_cart_display.sql:1` shop.cart_translation | — |
| 128 | `cart-translation.spec.ts:456` | Non-locale update preserves translations | POST `/store/carts/:id` | COVERED | `native/sql/19_cart_display.sql:10` shop.cart_line_display | — |
| 129 | `cart-translation.spec.ts:496` | Missing translation falls back | POST `/store/carts/:id` | COVERED | `native/sql/19_cart_display.sql:1` shop.cart_translation fallback | — |
| 130 | `cart-translation.spec.ts:540` | Existing locale applies to new items | POST `/store/carts/:id/line-items` | COVERED | `native/sql/19_cart_display.sql:1` shop.cart_translation | — |
| 131 | `cart-translation.spec.ts:575` | Tax line description translated | POST `/store/carts` | COVERED | `native/sql/19_cart_display.sql:10` shop.cart_line_display | — |
| 132 | `cart-translation.spec.ts:602` | Original tax line description | POST `/store/carts` | COVERED | `native/sql/19_cart_display.sql:10` shop.cart_line_display | — |
| 133 | `cart-translation.spec.ts:628` | Tax line translated on add | POST `/store/carts/:id/line-items` | COVERED | `native/sql/19_cart_display.sql:10` shop.cart_line_display | — |
| 134 | `cart-translation.spec.ts:665` | Tax line re-translated on locale update | POST `/store/carts/:id` | COVERED | `native/sql/19_cart_display.sql:10` shop.cart_line_display | — |
| 135 | `cart-translation.spec.ts:718` | Missing tax translation falls back | POST `/store/carts/:id` | COVERED | `native/sql/19_cart_display.sql:1` shop.cart_translation fallback | — |
| 136 | `cart-translation.spec.ts:771` | Tax lines translated per item | POST `/store/carts/:id/line-items` | COVERED | `native/sql/19_cart_display.sql:10` shop.cart_line_display | — |
| 137 | `cart-translation.spec.ts:917` | Shipping method name translated | POST `/store/carts/:id/shipping-methods` | COVERED | `native/sql/19_cart_display.sql` shipping name translation | — |
| 138 | `cart-translation.spec.ts:955` | Shipping method name re-translated | POST `/store/carts/:id` | COVERED | `native/sql/19_cart_display.sql` shipping name translation | — |
| 139 | `cart-translation.spec.ts:1008` | Missing shipping translation falls back | POST `/store/carts/:id/shipping-methods` | COVERED | `native/sql/19_cart_display.sql` shipping name fallback | — |
| 140 | `cart-allowed-fields.spec.ts:44` | +region.created_at honored | GET `/store/carts/:id?fields=...` | COVERED | `native/sql/20_cart.sql:71` shop.cart_get field selection | — |
| 141 | `cart-allowed-fields.spec.ts:54` | +region.metadata stripped | GET `/store/carts/:id?fields=...` | COVERED | `native/sql/20_cart.sql:68` shop.region_doc excludes metadata | — |
| 142 | `concurrent-promotions.spec.ts:43` | No duplicate adjustments | POST `/store/carts/:id/promotions` x3 | COVERED | `native/sql/29_pricing.sql` shop.pricing_lock_promotions advisory locks | — |
| 143 | `delete-line-item-ownership.spec.ts:123` | Cross-cart delete rejected | DELETE `/store/carts/:id/line-items/:id` | COVERED | `native/sql/21_lines.sql:200` shop.delete_line with shop.owned | — |
| 144 | `delete-line-item-ownership.spec.ts:154` | Own-cart delete reprices | DELETE `/store/carts/:id/line-items/:id` | COVERED | `native/sql/21_lines.sql:200` shop.delete_line | — |
| 145 | `cart-totals-query.spec.ts:52` | Explicit total fields via query.graph | query.graph | MISSING | Not applicable to native HTTP; totals in shop.cart_get | N/A — native HTTP returns totals directly |
| 146 | `cart-totals-query.spec.ts:82` | Bare wildcard via query.graph | query.graph | MISSING | Same as #145 | Same |
| 147 | `cart-totals-query.spec.ts:97` | Wildcard + explicit totals via query.graph | query.graph | MISSING | Same as #145 | Same |
| 148 | `cart-totals-query.spec.ts:110` | Scoped item totals via query.graph | query.graph | MISSING | Same as #145 | Same |
| 149 | `cart-totals-query.spec.ts:135` | Partial scoped selection via query.graph | query.graph | MISSING | Same as #145 | Same |
| 150 | `cart.spec.ts:9338` | Hook runs after promotions and taxes | Hook | MISSING | No workflow hook mechanism in native | Implement afterPromotionsApplied hook |
| 151 | `cart.spec.ts:9365` | Hook fires on all cart mutations | Hook | MISSING | Same as #150 | Same |
| 152 | `cart.spec.ts:9413` | Hook changes flow into totals | Hook | MISSING | Same as #150 | Same |
| 153 | `cart.spec.ts:9455` | Hook metadata preserved across refresh | Hook | MISSING | Same as #150 | Same |
| 154 | `cart.spec.ts:9484` | Hook skipped on promo-code change | Hook | MISSING | Same as #150 | Same |
| 155 | `cart.spec.ts:9517` | Hook error rejects cart change | Hook | MISSING | Same as #150 | Same |
| 156 | `cart.spec.ts:9551` | updateCartsStep empty input short-circuits | Workflow step | MISSING | No equivalent step in native | N/A — internal Medusa workflow |

---

## Blocker analysis

The 44 PARTIAL declarations cluster into five groups:

1. **Promotion allocation strategies (#77-89, 13 declarations)**: Native supports basic promotions but complex allocation (across/each, percentage, lowest-price-first, stacked, tax-inclusive) is not verified with fixtures. Requires multi-promotion seed data.

2. **Missing fixtures (#43-50, 56-59, 74, 96-98, 103-104, 108, 110-112, 121, 16 declarations)**: Behavior exists in the native SQL layer but the specific test scenario requires seed data that the current fixture does not provide (multi-country regions, non-automatic-tax regions, gift card products, digital products, multi-currency promotions, customer-targeted promotions, shared/fractional inventory, multi-profile products).

3. **Shipping amount auto-update (#16-19, 4 declarations)**: Native stores a fixed shipping amount when delivery_select is called. It does not recalculate when cart totals change due to line mutations or promotion changes.

4. **Shipping method auto-removal (#22, 63, 122, 3 declarations)**: Helper functions exist in p03_sql_writes.sql but are not wired into shop.line_changed, shop.contact, or shop.delete_line. PATCHES.md proposes the integration points.

5. **Workflow envelopes (#91-95, 5 declarations)**: Native validates promotion limits and campaign budgets but returns HTTP errors rather than Medusa's workflow result envelope with skipped_promo_codes.

The 18 MISSING declarations cluster into three groups:

1. **query.graph (#145-149, 5 declarations)**: Internal Medusa query layer not applicable to native HTTP. Totals are computed server-side in shop.cart_get.

2. **Workflow hooks (#150-155, 6 declarations)**: No hook mechanism exists in native for afterPromotionsApplied.

3. **Custom price (#26-29, 4 declarations)**: Native shop.add_line does not accept custom_price. Requires addToCartWorkflow equivalent.

Plus #20-21 (hook-related, 2 declarations) and #156 (internal step, 1 declaration).
