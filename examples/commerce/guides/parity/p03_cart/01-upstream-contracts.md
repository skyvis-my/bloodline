# p03 Cart — Upstream contracts (Medusa 2.25.6)

Lane p03 covers the store cart lifecycle, completed carts and cart totals
queries. Source: `/tmp/medusa-ref/integration-tests/http/__tests__/cart/`.
Route handlers: `/tmp/medusa-ref/packages/medusa/src/api/store/carts/`.

Spec files in this lane:

| File | Declarations |
|---|---:|
| `store/cart.spec.ts` | 128 |
| `store/cart-translation.spec.ts` | 17 |
| `store/cart-allowed-fields.spec.ts` | 2 |
| `store/cart-tax-data.spec.ts` | 1 |
| `store/concurrent-promotions.spec.ts` | 1 |
| `store/delete-line-item-ownership.spec.ts` | 2 |
| `cart-totals-query.spec.ts` | 5 |
| **Total** | **156** |

---

## 1. Cart retrieval — `GET /store/carts/:id`

| # | Spec | Line | Name | Method / Path | Request | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 1 | `store/cart.spec.ts` | 216 | should return 404 when trying to fetch a cart that does not exist | GET `/store/carts/fake` | — | 404 | Cart id does not exist. |

## 2. Cart creation — `POST /store/carts`

Body validator (`StoreCreateCart`): `region_id`, `shipping_address`, `billing_address`, `email`, `currency_code`, `items[] { variant_id, quantity, metadata }`, `sales_channel_id`, `promo_codes[]`, `metadata`, `locale`. Strict. Envelope response: `{ cart }`.

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 2 | `store/cart.spec.ts` | 226 | should successfully create a cart | POST `/store/carts` | `{ currency_code, sales_channel_id, region_id, shipping_address, items: [{variant_id, quantity}] }` | 200; `cart.items[].{unit_price: 1500, compare_at_unit_price: null, is_tax_inclusive: true, quantity: 1, tax_lines[{description, code: "CADEFAULT", rate: 5, provider_id: "system"}], adjustments: [] }` | Authenticated customer id is attached. |
| 3 | `store/cart.spec.ts` | 264 | should throw when the shipping address country is not within the region | POST `/store/carts` | `{ sales_channel_id, region_id, shipping_address: {..., country_code: "dk"}, items }` | 400; `message = "Country with code dk is not within region <name>"` | Country must be within the region. |
| 4 | `store/cart.spec.ts` | 287 | should reject a currency_code that does not match the region's currency | POST `/store/carts` | `{ currency_code: "eur", region_id: usd-region, items }` | 400; message contains `"does not match the region's currency code"` | Cart currency must equal the region currency. |
| 5 | `store/cart.spec.ts` | 337 | should successfully create a cart with a line item with quantity and calculate prices based on the correct quantity | POST `/store/carts` | `{ region_id, sales_channel_id, items: [{variant_id, quantity: 6}] }` | 200; `cart` matches expected totals (unit_price * 6) | Price scales with quantity. |
| 6 | `store/cart.spec.ts` | 431 | should successfully create a cart with a line items for the same variant with different quantities and calculate prices based on the correct quantity | POST `/store/carts` | Two `items` entries for the same variant with different quantities | 200; cart totals reflect merged quantity | Same-variant items merge on create. |
| 7 | `store/cart.spec.ts` | 606 | should successfully create cart with price from price list | POST `/store/carts` | `{ items: [{variant_id, quantity: 1}] }` | 200; `cart.items[].unit_price` equals sale price list entry | Sale price list entry is used. |
| 8 | `store/cart.spec.ts` | 683 | should apply customer group prices when an authenticated customer creates a cart | POST `/store/carts` | Authenticated customer; `{ items }` | 200; `cart.items[].unit_price` matches customer-group price | Customer group price rule matches. |
| 9 | `store/cart.spec.ts` | 705 | should not resolve a registered customer from the email when creating a cart without authentication | POST `/store/carts` | Unauthenticated; `{ email: registered, items }` | 200; `cart.customer_id != registered.id` | Email alone does not resolve a customer. |
| 10 | `store/cart.spec.ts` | 732 | should not resolve a registered customer from the email when updating a cart without authentication | POST `/store/carts/:id` | Unauthenticated update with `email` | 200; `cart.customer_id != registered.id` | Same rule on update. |

## 3. Line-item add — `POST /store/carts/:id/line-items`

Body: `{ variant_id, quantity (>0), metadata }`. Envelope: `{ cart }`.

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 11 | `store/cart.spec.ts` | 914 | should add item to cart | POST `/store/carts/:id/line-items` | `{ variant_id, quantity }` | 200; cart contains item with `promotion_id` if auto-promotion | Item added; promotions applied. |
| 12 | `store/cart.spec.ts` | 957 | should return a 400 instead of a 500 when adding a variant with no price | POST `/store/carts/:id/line-items` | `{ variant_id: no-price-variant, quantity }` | 400; `message = "Variants with IDs <id> do not have a price"` | No-price variant is rejected gracefully. |
| 13 | `store/cart.spec.ts` | 1007 | should add item to cart and calculate prices based on item quantity | POST `/store/carts/:id/line-items` | `{ variant_id, quantity }` | 200; totals scale with quantity | Price × quantity. |
| 14 | `store/cart.spec.ts` | 1314 | should update a cart line item quantity and calculate prices based the new item quantity | POST `/store/carts/:id/line-items/:id` | `{ quantity }` | 200; totals re-computed | Quantity update re-prices. |
| 15 | `store/cart.spec.ts` | 1478 | should remove promotions when promotion is no longer in active state | POST `/store/carts/:id/line-items` | `{ variant_id, quantity }` after admin deactivates promotion | 200; cart no longer carries the promotion adjustment | Inactive promotion adjustments are dropped. |
| 16 | `store/cart.spec.ts` | 1554 | should update shipping method amount when cart totals change | POST `/store/carts/:id/line-items` | `{ variant_id, quantity }` | 200; `cart.shipping_methods[].amount` re-priced against new total | Custom shipping-option pricing re-runs. |
| 17 | `store/cart.spec.ts` | 1679 | should price shipping on the discounted item total when quantity increases | POST `/store/carts/:id/line-items/:id` | `{ quantity }` | 200; shipping amount = discounted item total | Percentage promotion base for shipping. |
| 18 | `store/cart.spec.ts` | 1714 | should price shipping on the discounted item total when quantity decreases | POST `/store/carts/:id/line-items/:id` | `{ quantity }` | 200; shipping amount re-priced | Same rule on decrease. |
| 19 | `store/cart.spec.ts` | 1748 | should price shipping on the discounted item total when a promotion code is applied | POST `/store/carts/:id/promotions` | `{ promo_codes: [code] }` | 200; shipping amount = discounted total | Promotion code triggers shipping re-price. |
| 20 | `store/cart.spec.ts` | 1782 | should apply a promotion once when the setPromotionContext hook returns the cart lines and shipping is re-priced | POST `/store/carts/:id/promotions` | `{ promo_codes: [code] }` | 200; shipping amount matches discount | Hook sees cart lines; no double apply. |
| 21 | `store/cart.spec.ts` | 1819 | should report promotions skipped after shipping is re-priced | Workflow `updateCartPromotionsWorkflow` | `{ promo_codes, cart_id }` | `result.skipped_promo_codes = [{ code: "FREE_SHIPPING", reason: "campaign_budget_exceeded" }]` | Skipped codes surfaced. |
| 22 | `store/cart.spec.ts` | 1903 | should remove shipping methods when they are no longer valid for the cart | POST `/store/carts/:id/line-items` | `{ variant_id, quantity }` | 200; `cart.shipping_methods` empty | Invalid shipping methods auto-removed. |
| 23 | `store/cart.spec.ts` | 1937 | should update payment collection upon changing shipping option | POST `/store/carts/:id/shipping-methods` | `{ option_id }` | 200; `cart.payment_collection.amount` matches new shipping total | Payment collection re-syncs. |
| 24 | `store/cart.spec.ts` | 2002 | should add item to cart with tax lines multiple times | POST `/store/carts/:id/line-items` | Two adds with different variants | 200; each item has its own tax lines | Tax lines per item. |
| 25 | `store/cart.spec.ts` | 2087 | should update the correct line item when multiple items exist for the same variant with different metadata | POST `/store/carts/:id/line-items` | `{ variant_id, quantity, metadata }` | 200; `cart.items.length == 2`; targeted item updated | Metadata distinguishes lines. |
| 26 | `store/cart.spec.ts` | 2135 | should create a new line item when adding same variant with custom price that differs from existing custom price item | Workflow `addToCartWorkflow` | `{ variant_id, quantity, metadata, custom_price }` | 200; `cart.items.length == 3` | Custom price difference ⇒ new line. |
| 27 | `store/cart.spec.ts` | 2191 | should update quantity when adding same variant with matching custom price | Workflow `addToCartWorkflow` | Same variant + matching custom price | 200; `cart.items.length == 2`; quantity merged | Matching custom price merges. |
| 28 | `store/cart.spec.ts` | 2241 | should create a new line item when adding same variant with same metadata but different custom price | Workflow `addToCartWorkflow` | Same variant + same metadata + different custom price | 200; `cart.items.length == 3` | Custom price difference ⇒ new line. |
| 29 | `store/cart.spec.ts` | 2302 | should accumulate quantity when adding same variant with same metadata and same custom price | Workflow `addToCartWorkflow` | Same variant + same metadata + same custom price | 200; `cart.items.length == 2`; quantity merged | Quantities accumulate. |
| 30 | `store/cart.spec.ts` | 2422 | should add price from price list and set compare_at_unit_price | POST `/store/carts/:id/line-items` | `{ variant_id, quantity }` | 200; `cart.items[].unit_price` = sale price; `compare_at_unit_price` set | Sale price list sets compare-at. |
| 31 | `store/cart.spec.ts` | 2465 | should add price from price list associated to a customer group when customer rules match | POST `/store/carts/:id/line-items` | Authenticated customer; `{ variant_id, quantity }` | 200; customer-group price applied | Customer-group price rule matches. |
| 32 | `store/cart.spec.ts` | 2584 | should re-calculate the price of a merged line item based on the resulting quantity | POST `/store/carts/:id/line-items` | Merge same variant with quantity-based price | 200; `cart.items.length == 1`; price matches tier | Quantity-based price list re-runs. |
| 33 | `store/cart.spec.ts` | 2611 | should set compare_at_unit_price when a line item's quantity is updated | POST `/store/carts/:id/line-items/:id` | `{ quantity }` | 200; `cart.items[0].compare_at_unit_price` set | Compare-at updates on quantity change. |
| 34 | `store/cart.spec.ts` | 2712 | should update is_tax_inclusive of a merged line item with its new price | POST `/store/carts/:id/line-items` | Merge variant with different tax-inclusive price | 200; `cart.items[0].is_tax_inclusive` updated | Tax inclusivity follows price. |
| 35 | `store/cart.spec.ts` | 2744 | should update is_tax_inclusive of a line item with its new price when its quantity is updated | POST `/store/carts/:id/line-items/:id` | `{ quantity }` | 200; `is_tax_inclusive` updated | Tax inclusivity follows quantity-tier price. |
| 36 | `store/cart.spec.ts` | 2812 | should add item to cart even if no inventory locations | POST `/store/carts/:id/line-items` | `{ variant_id, quantity }` with `manage_inventory: true, allow_backorder: true`, no inventory locations | 200 | Backorder allows add without locations. |
| 37 | `store/cart.spec.ts` | 2825 | should add item to cart even if inventory is empty | POST `/store/carts/:id/line-items` | `{ variant_id, quantity }` with empty inventory | 200 | Backorder allows add with zero stock. |

## 4. Line-item update — `POST /store/carts/:id/line-items/:id`

Body: `{ quantity (>=0), metadata }`. Envelope: `{ cart }`.

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 38 | `store/cart.spec.ts` | 2885 | should update cart's line item | POST `/store/carts/:id/line-items/:id` | `{ quantity, metadata }` | 200; cart reflects updated item | Line item update. |

## 5. Cart update — `POST /store/carts/:id`

Body (`StoreUpdateCart`): `region_id`, `email`, `billing_address`, `shipping_address`, `sales_channel_id`, `metadata`, `promo_codes[]`, `locale`. Strict. Envelope: `{ cart }`.

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 39 | `store/cart.spec.ts` | 5557 | should fail to update the sales channel to one that isn't associated with the publishable key | POST `/store/carts/:id` | `{ sales_channel_id: other }` | 400; `errors = ["Sales channel ID in payload <id> is not associated with the Publishable API Key in the header."]` | Publishable-key scope enforced. |
| 40 | `store/cart.spec.ts` | 5581 | should update the cart when the sales channel is associated with the publishable key or isn't passed | POST `/store/carts/:id` | `{ sales_channel_id: scoped }` and then without | 200; cart updated | Scoped key allows; omit is fine. |
| 41 | `store/cart.spec.ts` | 5603 | should update prices when region is changed | POST `/store/carts/:id` | `{ region_id: new }` | 200; prices re-computed for new region | Region change re-prices. |
| 42 | `store/cart.spec.ts` | 5665 | should update a cart with promo codes with a replace action | POST `/store/carts/:id` | `{ promo_codes: [new] }` | 200; previous adjustments replaced | Promo update is replace. |
| 43 | `store/cart.spec.ts` | 5745 | should not add a promotion that belongs to a different currency than the cart | POST `/store/carts/:id` | `{ promo_codes: [wrong-currency] }` | 200; no adjustment added | Currency mismatch ignored. |
| 44 | `store/cart.spec.ts` | 5795 | should not generate tax lines if automatic taxes is false | POST `/store/carts/:id` | `{ shipping_address: {...} }` on a region with `automatic_taxes: false` | 200; no tax lines | Automatic-taxes flag respected. |
| 45 | `store/cart.spec.ts` | 5840 | should refresh tax lines when the shipping address province changes | POST `/store/carts/:id` | `{ shipping_address: { province: "NY" } }` | 200; tax lines refreshed | Province change refreshes taxes. |
| 46 | `store/cart.spec.ts` | 5896 | should refresh tax lines when a country-only shipping address is set on a multi-country region cart | POST `/store/carts/:id` | `{ shipping_address: { country_code } }` | 200; tax lines refreshed | Country-only address refreshes taxes. |
| 47 | `store/cart.spec.ts` | 5957 | should refresh tax lines when the shipping country changes within a multi-country region | POST `/store/carts/:id` | `{ shipping_address: { country_code: new } }` | 200; tax lines refreshed | Country change refreshes taxes. |
| 48 | `store/cart.spec.ts` | 6024 | should refresh tax lines when the shipping address is switched to a different address id | POST `/store/carts/:id` | `{ shipping_address_id: new }` | 200; tax lines refreshed | Address-id change refreshes taxes. |
| 49 | `store/cart.spec.ts` | 6079 | should not generate tax lines for gift card products | POST `/store/carts/:id` | `{ items: [gift-card] }` | 200; no tax lines on gift-card items | Gift cards exempt from tax. |
| 50 | `store/cart.spec.ts` | 6145 | should not generate tax lines for gift card products when taxes are recalculated | POST `/store/carts/:id/taxes` | `{}` | 200; no tax lines on gift-card items | Gift cards exempt on recalc. |
| 51 | `store/cart.spec.ts` | 6220 | should refresh the payment collection when recalculating taxes changes the cart total | POST `/store/carts/:id/taxes` | `{}` | 200; `payment_collection.amount` matches new total; `payment_sessions = []` | Payment collection re-syncs on tax change. |
| 52 | `store/cart.spec.ts` | 6291 | should not recalculate taxes for a completed cart | POST `/store/carts/:id/taxes` | `{}` on a cart with `completed_at` set | 400; `message = "Cart <id> is already completed."` | Completed cart rejects tax recalc. |
| 53 | `store/cart.spec.ts` | 6306 | should update a cart's region, sales channel, customer data and tax lines | POST `/store/carts/:id` | `{ region_id, sales_channel_id, email }` | 200; cart reflects all changes | Multi-field update. |
| 54 | `store/cart.spec.ts` | 6342 | should update tax lines on cart items when region changes | POST `/store/carts/:id` | `{ region_id: new }` | 200; tax lines updated | Region change refreshes taxes. |
| 55 | `store/cart.spec.ts` | 6378 | should update region + set shipping address country code to dk when region has only one country | POST `/store/carts/:id` | `{ region_id: dk-region }` | 200; `shipping_address.country_code = "dk"` | Single-country region auto-sets country. |
| 56 | `store/cart.spec.ts` | 6404 | should update region + set shipping address to null when region has more than one country | POST `/store/carts/:id` | `{ region_id: multi-country }` | 200; `shipping_address = null` | Multi-country region clears address. |
| 57 | `store/cart.spec.ts` | 6440 | should update region and shipping address when country code is within region | POST `/store/carts/:id` | `{ region_id, shipping_address: { country_code: valid } }` | 200; both updated | Valid country accepted. |
| 58 | `store/cart.spec.ts` | 6467 | should accept an upper-case shipping address country code within the region | POST `/store/carts/:id` | `{ shipping_address: { country_code: "US" } }` | 200; `shipping_address.country_code = "us"` | Country code normalized to lower case. |
| 59 | `store/cart.spec.ts` | 6479 | should accept any shipping address country code when the region has no countries | POST `/store/carts/:id` | `{ region_id: no-countries-region, shipping_address: { country_code: "dk" } }` | 200; country accepted | No-countries region accepts any country. |
| 60 | `store/cart.spec.ts` | 6495 | should throw when updating shipping address country code when country is not within region | POST `/store/carts/:id` | `{ shipping_address: { country_code: "dk" } }` | 400; `message = "Country with code dk is not within region <name>"` | Country must be in region. |
| 61 | `store/cart.spec.ts` | 6514 | should throw when updating region and shipping address, but shipping address country code is not within region | POST `/store/carts/:id` | `{ region_id, shipping_address: { country_code: "dk" } }` | 400; same message | Country must be in the new region. |
| 62 | `store/cart.spec.ts` | 6534 | should remove tax lines on cart items and shipping methods when country changes and there is no tax region for that country | POST `/store/carts/:id` | `{ shipping_address: { country_code: it } }` (no tax region for IT) | 200; no tax lines | No tax region ⇒ no tax lines. |
| 63 | `store/cart.spec.ts` | 6667 | should remove invalid shipping methods | POST `/store/carts/:id` | `{ region_id: new }` | 200; invalid shipping methods removed | Region change drops invalid shipping. |
| 64 | `store/cart.spec.ts` | 6793 | should update email irregardless of registered customer | POST `/store/carts/:id` | `{ email }` | 200; cart email updated | Email updates without customer resolution. |

## 6. Customer transfer — `POST /store/carts/:id/customer`

Body: empty strict object. Requires customer authentication. Envelope: `{ cart }`.

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 65 | `store/cart.spec.ts` | 8885 | should throw 401 when user is not logged in as a customer | POST `/store/carts/:id/customer` | `{}` with store (non-customer) headers | 401 | Customer auth required. |
| 66 | `store/cart.spec.ts` | 8893 | should throw error when cart does not exist | POST `/store/carts/does-not-exist/customer` | `{}` | 404; `message = "Cart id not found: does-not-exist"` | Cart must exist. |
| 67 | `store/cart.spec.ts` | 8908 | should successfully update cart customer when cart is without customer | POST `/store/carts/:id/customer` | `{}` | 200; cart.customer_id = caller | Guest cart transfer. |
| 68 | `store/cart.spec.ts` | 8927 | should successfully update cart customer when cart has a guest customer | POST `/store/carts/:id/customer` | `{}` | 200; cart.customer_id updated | Guest customer replaced. |
| 69 | `store/cart.spec.ts` | 8963 | should successfully update cart customer when customer already owns the cart | POST `/store/carts/:id/customer` | `{}` | 200; no-op success | Idempotent. |

## 7. Shipping methods — `POST /store/carts/:id/shipping-methods`

Body (`StoreAddCartShippingMethods`): union of `{ option_id, data? }` or array of those. Envelope: `{ cart }`.

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 70 | `store/cart.spec.ts` | 9123 | should add shipping method to cart | POST `/store/carts/:id/shipping-methods` | `{ option_id }` | 200; `cart.shipping_methods[]` contains the method | Shipping method added. |
| 71 | `store/cart.spec.ts` | 9178 | should add shipping method with tax rate override to cart | POST `/store/carts/:id/shipping-methods` | `{ option_id }` where option has tax rate override | 200; `cart.shipping_methods[].tax_lines` reflect override | Tax rate override applied. |
| 72 | `store/cart.spec.ts` | 9233 | should throw when prices are not setup for shipping option | POST `/store/carts/:id/shipping-methods` | `{ option_id }` with no price in cart currency | `{ type: "invalid_data", message: "Shipping options with IDs <id> do not have a price" }` | Price required in cart currency. |
| 73 | `store/cart.spec.ts` | 9264 | should throw when shipping option id is not found | POST `/store/carts/:id/shipping-methods` | `{ option_id: "does-not-exist" }` | 400; `{ type: "invalid_data", message: "Shipping Options are invalid for cart." }` | Unknown option rejected. |

## 8. Promotions — `POST /store/carts/:id/promotions`, `DELETE /store/carts/:id/promotions`

Body: `{ promo_codes: string[] }`. Envelope: `{ cart }`.

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 74 | `store/cart.spec.ts` | 6843 | should only apply promotion on discountable items | POST `/store/carts/:id` | `{ promo_codes: [code] }` | 200; adjustments only on discountable items | Non-discountable items skipped. |
| 75 | `store/cart.spec.ts` | 6934 | should throw an error when adding a promotion that does not exist | POST `/store/carts/:id` | `{ promo_codes: [invalid] }` | 400; `type: "invalid_data"`, `message = "The promotion code <code> is invalid"` | Invalid code rejected. |
| 76 | `store/cart.spec.ts` | 6952 | should remove promotion adjustments when promotion is deleted | POST `/store/carts/:id` after `DELETE /admin/promotions/:id` | `{ promo_codes: [deleted] }` | 200; no adjustments | Deleted promotion has no effect. |
| 77 | `store/cart.spec.ts` | 6998 | should add a 100 USD tax exclusive promotion for a 105 USD tax inclusive item and logically result in a 0 total with tax 5% | POST `/store/carts/:id` | `{ promo_codes: [taxExclPromotion.code] }` | 200; `cart.total = 0` | Tax-exclusive promotion zeroes tax-inclusive item. |
| 78 | `store/cart.spec.ts` | 7115 | should add a 105 USD tax inclusive promotion (fixed, across, apply_to_quantity=1) for a 105 USD tax inclusive item and logically result in a 0 total with tax 5% | POST `/store/carts/:id` | `{ promo_codes: [code] }` | 200; `cart.total = 0` | Fixed across promotion zeroes item. |
| 79 | `store/cart.spec.ts` | 7234 | should add a 105 USD tax inclusive promotion (fixed, across, apply_to_quantity=1) for two 105 USD tax inclusive items and logically result in a 105 total with tax 5% | POST `/store/carts/:id` | `{ promo_codes: [code] }` | 200; `cart.total = 105` | Across applies once. |
| 80 | `store/cart.spec.ts` | 7353 | should add a 105 USD tax inclusive promotion (fixed, each, max_quantity=2) for two 105 USD tax inclusive items and logically result in a 0 total with tax 5% | POST `/store/carts/:id` | `{ promo_codes: [code] }` | 200; `cart.total = 0` | Each applies per item. |
| 81 | `store/cart.spec.ts` | 7472 | should add two tax inclusive promotions (50,100) (fixed, across) for two 105 USD tax inclusive items | POST `/store/carts/:id` | Two promotions | 200; totals reflect both | Stacked promotions. |
| 82 | `store/cart.spec.ts` | 7609 | should verify that reapplying the same promotion code after the cart total has been reduced to zero does not incorrectly remove existing adjustments | POST `/store/carts/:id` | `{ promo_codes: [code] }` twice | 200; adjustments preserved | Re-apply is idempotent. |
| 83 | `store/cart.spec.ts` | 7747 | should add a 1500 USD tax inclusive promotion (fixed, across) for 50x 29,95 USD tax inclusive items and logically result in a 0 total with tax 5% | POST `/store/carts/:id` | `{ promo_codes: [code] }` | 200; `cart.total = 0` | Large quantity across promotion. |
| 84 | `store/cart.spec.ts` | 7863 | should apply promotions to multiple quantity of the same product | POST `/store/carts/:id` | `{ promo_codes: [code] }` | 200; adjustments × quantity | Multi-quantity promotion. |
| 85 | `store/cart.spec.ts` | 7966 | should apply a percentage promotion to a cart | POST `/store/carts/:id` | `{ promo_codes: [code] }` | 200; discount matches percentage | Percentage promotion. |
| 86 | `store/cart.spec.ts` | 8029 | should not apply a percentage promotion to a cart if cart currency is not the same as the promotion currency | POST `/store/carts/:id` | `{ promo_codes: [code] }` (wrong currency) | 200; no adjustment | Currency mismatch ignored. |
| 87 | `store/cart.spec.ts` | 8090 | should apply fixed promotion to lowest priced items first and respect max_quantity across cart | POST `/store/carts/:id` | `{ promo_codes: [code] }` | 200; adjustments on lowest-priced items first | Lowest-price-first allocation. |
| 88 | `store/cart.spec.ts` | 8194 | should distribute promotion across multiple items when max_quantity exceeds first item quantity | POST `/store/carts/:id` | `{ promo_codes: [code] }` | 200; adjustments span items | Cross-item distribution. |
| 89 | `store/cart.spec.ts` | 8294 | should apply percentage promotion with once allocation to lowest priced items | POST `/store/carts/:id` | `{ promo_codes: [code] }` | 200; adjustments on lowest-priced items | Once allocation. |
| 90 | `store/cart.spec.ts` | 8401 | should add promotions and refresh payment collection | POST `/store/carts/:id/promotions` | `{ promo_codes: [code] }` | 200; `cart.total = 1395`, `discount_total = 105`, `payment_collection.amount = 1395`, `items[].adjustments[].{code, promotion_id, amount: 100}` | Payment collection re-syncs. |
| 91 | `store/cart.spec.ts` | 8466 | should return promotion_limit_exceeded when promotion has reached its usage limit | Workflow `updateCartPromotionsWorkflow` | `{ promo_codes: ["MAXED_OUT"], cart_id }` | `result.skipped_promo_codes = [{ code: "MAXED_OUT", reason: "promotion_limit_exceeded" }]` | Limit exceeded surfaced. |
| 92 | `store/cart.spec.ts` | 8511 | should return campaign_budget_exceeded when the campaign budget is exhausted | Workflow `updateCartPromotionsWorkflow` | `{ promo_codes: ["NO_BUDGET"], cart_id }` | `result.skipped_promo_codes = [{ code: "NO_BUDGET", reason: "campaign_budget_exceeded" }]` | Budget exceeded surfaced. |
| 93 | `store/cart.spec.ts` | 8583 | should throw when neither cart_id nor cart is provided | Workflow `updateCartPromotionsWorkflow` | `{}` | `errors` array populated | Missing cart_id rejected. |
| 94 | `store/cart.spec.ts` | 8604 | should return an empty skipped_promo_codes array when all promotions are applied successfully | Workflow `updateCartPromotionsWorkflow` | `{ promo_codes: [code], cart_id }` | `result.skipped_promo_codes = []` | All applied. |
| 95 | `store/cart.spec.ts` | 8631 | should report only skipped codes when mixing valid and limit-exceeded promotions | Workflow `updateCartPromotionsWorkflow` | `{ promo_codes: [valid, exceeded], cart_id }` | `result.skipped_promo_codes = [{ code: "EXCEEDED_50OFF", reason: "promotion_limit_exceeded" }]` | Partial skip. |
| 96 | `store/cart.spec.ts` | 8724 | should apply the promotion to the targeted customer's cart | POST `/store/carts/:id/promotions` | `{ promo_codes: [customerPromotion.code] }` | 200; `cart.discount_total = 105`, `items[].adjustments[].{code: "CUSTOMER_ONLY", promotion_id, amount: 100}` | Targeted customer gets discount. |
| 97 | `store/cart.spec.ts` | 8745 | should not apply the promotion to another customer's cart | POST `/store/carts/:id/promotions` | `{ promo_codes: [customerPromotion.code] }` | 200; `discount_total = 0`, `adjustments = []` | Other customer denied. |
| 98 | `store/cart.spec.ts` | 8771 | should not apply the promotion to a guest cart | POST `/store/carts/:id/promotions` | `{ promo_codes: [customerPromotion.code] }` | 200; `discount_total = 0`, `adjustments = []` | Guest denied. |
| 99 | `store/cart.spec.ts` | 8789 | should remove promotions and recalculate payment_collection amount | DELETE `/store/carts/:id/promotions` | `{ promo_codes: [code] }` | 200; `cart` without adjustments; `payment_collection.amount` re-synced | Promotion removed. |

## 9. Tax calculation — `POST /store/carts/:id/taxes`

Body: empty (select params only). Envelope: `{ cart }`.

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 100 | `store/cart-tax-data.spec.ts` | 94 | should persist provider data on cart line item tax lines | POST `/store/carts/:id/taxes` | `{}` | 200; `cart.items[0].tax_lines[]` contains `{code: "GB_STD", rate: 20, provider_id: "tax-data-provider", data: {state_rate: 4.0, county_rate: 3.0, city_rate: 1.9}}` | Provider data persisted. |

## 10. Cart completion — `POST /store/carts/:id/complete`

Body: empty. Envelope: `{ type: "order" | "cart", order?, cart?, error? }`.

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 101 | `store/cart.spec.ts` | 3039 | should successfully complete cart and fail on concurrent complete | POST `/store/carts/:id/complete` | `{}` × 5 concurrent | All 5 succeed with same `order`; `order.{id, currency_code, credit_lines[{amount: 100, reference: "test", reference_id: "test"}], items[{unit_price: 1500, compare_at_unit_price: null, quantity: 1}]}` | Concurrent completes converge. |
| 102 | `store/cart.spec.ts` | 3113 | should successfully complete cart | POST `/store/carts/:id/complete` | `{}` | 200; same order shape | Standard completion. |
| 103 | `store/cart.spec.ts` | 3170 | should successfully complete cart with pre existing captured payment session | POST `/store/carts/:id/complete` | `{}` | 200; order returned | Captured session accepted. |
| 104 | `store/cart.spec.ts` | 3232 | should successfully complete cart with credit lines alone | POST `/store/carts/:id/complete` | `{}` | 200; order returned | Credit lines cover payment. |
| 105 | `store/cart.spec.ts` | 3279 | should successfully complete cart with promotions | POST `/store/carts/:id/complete` | `{}` | 200; order returned with promotion adjustments | Promotions preserved on order. |
| 106 | `store/cart.spec.ts` | 3333 | should fail to complete a cart if that would exceed the promotion limit | POST `/store/carts/:id/complete` | `{}` | 400; `{ type: "not_allowed", message: "Promotion usage exceeds the budget limit." }` | Promotion limit enforced. |
| 107 | `store/cart.spec.ts` | 3547 | should fail to complete a cart if the promotion's campaign has ended | POST `/store/carts/:id/complete` | `{}` | 400; `{ type: "not_allowed", message: "Promotion <code> is not active." }`; `cart.completed_at = null`, `promotion.used = 0` | Ended campaign blocks completion. |
| 108 | `store/cart.spec.ts` | 3678 | should successfully complete cart without shipping for digital products | POST `/store/carts/:id/complete` | `{}` | 200; order returned; `items[].requires_shipping = false` | Digital product skips shipping. |
| 109 | `store/cart.spec.ts` | 3820 | should add price from price list and set compare_at_unit_price for order item | POST `/store/carts/:id/complete` | `{}` | 200; order items reflect sale price and compare_at | Sale price preserved on order. |
| 110 | `store/cart.spec.ts` | 4022 | should complete a cart with inventory item shared between variants | POST `/store/carts/:id/complete` | `{}` | 200; order returned; reservations created | Shared inventory reserved. |
| 111 | `store/cart.spec.ts` | 4267 | should respect fractional availability when adding line items | POST `/store/carts/:id/line-items` | `{ variant_id, quantity }` with fractional availability | 200 for within stock; 400 for overstock | Fractional inventory enforced. |
| 112 | `store/cart.spec.ts` | 4312 | should complete a cart consuming fractional quantities of a shared inventory item | POST `/store/carts/:id/complete` | `{}` | 200; order returned; reservations and levels reflect fractional consumption | Fractional reservation. |
| 113 | `store/cart.spec.ts` | 4394 | should preserve tax line data field on order after cart completion | POST `/store/carts/:id/complete` | `{}` | 200; `order.items[0].tax_lines[]` contains `{code: "GB_STD", provider_id: "tax-data-provider", data: {state_rate: 4.0, county_rate: 3.0, city_rate: 1.9}}` | Provider data preserved on order. |
| 114 | `store/cart.spec.ts` | 4580 | should keep the country and taxes of a single-country region cart when the shipping address is updated without a country code | POST `/store/carts/:id/complete` | `{}` | 200; `order.tax_total = 200`; country preserved | Single-country region keeps country. |
| 115 | `store/cart.spec.ts` | 4606 | should fail to complete a cart with automatic taxes when the shipping address has no country code | POST `/store/carts/:id/complete` | `{}` | 400; `message = "Cannot complete a cart whose shipping address has no country, as it's required to calculate taxes"` | Country required for taxes. |
| 116 | `store/cart.spec.ts` | 4625 | should fail to complete a cart whose shipping address country is not within its region | POST `/store/carts/:id/complete` | `{}` | 400; `message = "Country with code us is not within region Taxed Region"` | Country must be in region. |
| 117 | `store/cart.spec.ts` | 4644 | should fail to complete an empty cart via the store endpoint | POST `/store/carts/:id/complete` | `{}` | 400; `message = "Cannot complete a cart with no items"` | Empty cart rejected. |
| 118 | `store/cart.spec.ts` | 4682 | should successfully complete a cart with items (regression guard) | POST `/store/carts/:id/complete` | `{}` | 200; `{ type: "order", order: {...} }` | Baseline completion. |
| 119 | `store/cart.spec.ts` | 4803 | should fail to complete the cart if no shipping method is selected and items require shipping | POST `/store/carts/:id/complete` | `{}` | 400; `message = "No shipping method selected but the cart contains items that require shipping."` | Shipping required. |
| 120 | `store/cart.spec.ts` | 4843 | should fail to complete the cart if the shipping profile of a product is not supported by the shipping method | POST `/store/carts/:id/complete` | `{}` | 400; `message = "The cart items require shipping profiles that are not satisfied by the current shipping methods"` | Shipping profile must match. |
| 121 | `store/cart.spec.ts` | 5003 | should complete a cart that spans two shipping profiles when each profile has a shipping method | POST `/store/carts/:id/complete` | `{}` | 200; `{ type: "order", order: {...} }`; `cart.shipping_methods.length = 2`, `shipping_total = 1500` | Multi-profile completion. |
| 122 | `store/cart.spec.ts` | 5259 | should auto-remove a shipping method when the last item for its profile is removed from the cart | POST `/store/carts/:id/line-items/:id` (DELETE) | — | 200; `cart.shipping_methods.length = 1` | Auto-remove on last item. |

## 11. Cart translation — locale-driven text

Body: `{ locale }` on create/update. Envelope: `{ cart }`.

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 123 | `store/cart-translation.spec.ts` | 247 | should create a cart with translated items when locale is provided | POST `/store/carts` | `{ locale: "fr-FR", items }` | 200; `items[].{product_title: "T-Shirt Medusa", product_description: "Un t-shirt en coton confortable", variant_title: "Petit"}` | Locale translates items. |
| 124 | `store/cart-translation.spec.ts` | 275 | should create a cart with original values when no locale is provided | POST `/store/carts` | `{ items }` | 200; `items[].{product_title: "Medusa T-Shirt", product_description: "A comfortable cotton t-shirt", variant_title: "Small"}` | Default locale uses originals. |
| 125 | `store/cart-translation.spec.ts` | 300 | should translate new items using the cart's locale | POST `/store/carts/:id/line-items` | `{ variant_id, quantity }` | 200; new item translated | Cart locale applies to new items. |
| 126 | `store/cart-translation.spec.ts` | 334 | should translate multiple items added to cart | POST `/store/carts/:id/line-items` | Two adds | 200; both items translated | Multiple items translated. |
| 127 | `store/cart-translation.spec.ts` | 393 | should re-translate all items when locale is updated | POST `/store/carts/:id` | `{ locale: "de-DE" }` | 200; items re-translated to German | Locale update re-translates. |
| 128 | `store/cart-translation.spec.ts` | 456 | should not re-translate items when locale is not changed | POST `/store/carts/:id` | `{ email }` | 200; items unchanged | Non-locale update preserves translations. |
| 129 | `store/cart-translation.spec.ts` | 496 | should handle updating to a locale with no translations | POST `/store/carts/:id` | `{ locale: "ja-JP" }` | 200; items revert to originals | Missing translation falls back. |
| 130 | `store/cart-translation.spec.ts` | 540 | should maintain translations when adding items to a cart with existing locale | POST `/store/carts/:id/line-items` | `{ variant_id, quantity }` | 200; all items translated | Existing locale applies to new items. |
| 131 | `store/cart-translation.spec.ts` | 575 | should translate tax line descriptions when creating a cart with locale | POST `/store/carts` | `{ locale: "fr-FR", items }` | 200; `items[].tax_lines[].description = "Taxe de vente US"` | Tax line description translated. |
| 132 | `store/cart-translation.spec.ts` | 602 | should use original tax line description when no locale is provided | POST `/store/carts` | `{ items }` | 200; `items[].tax_lines[].description = "US Sales Tax"` | Default description used. |
| 133 | `store/cart-translation.spec.ts` | 628 | should translate tax line descriptions when adding items to cart with locale | POST `/store/carts/:id/line-items` | `{ variant_id, quantity }` | 200; `items[].tax_lines[].description = "US Umsatzsteuer"` | Tax line description translated on add. |
| 134 | `store/cart-translation.spec.ts` | 665 | should re-translate tax line descriptions when cart locale is updated | POST `/store/carts/:id` | `{ locale: "de-DE" }` | 200; tax line description updated | Tax line description re-translated. |
| 135 | `store/cart-translation.spec.ts` | 718 | should revert to original tax line description when locale has no translation | POST `/store/carts/:id` | `{ locale: "ja-JP" }` | 200; tax line description = original | Missing tax translation falls back. |
| 136 | `store/cart-translation.spec.ts` | 771 | should translate tax lines for all items when multiple items are added | POST `/store/carts/:id/line-items` | Two adds | 200; all items' tax lines translated | Tax lines translated per item. |
| 137 | `store/cart-translation.spec.ts` | 917 | should add shipping method with translated name when cart has locale | POST `/store/carts/:id/shipping-methods` | `{ option_id }` | 200; `shipping_methods[].name = "Expédition Standard"` | Shipping method name translated. |
| 138 | `store/cart-translation.spec.ts` | 955 | should update shipping method name when cart locale changes | POST `/store/carts/:id` | `{ locale: "de-DE" }` | 200; `shipping_methods[].name = "Standardversand"` | Shipping method name re-translated. |
| 139 | `store/cart-translation.spec.ts` | 1008 | should use original shipping option name when no translation exists | POST `/store/carts/:id/shipping-methods` | `{ option_id }` with `locale: "ja-JP"` | 200; `shipping_methods[].name = "Standard Shipping"` | Missing shipping translation falls back. |

## 12. AllowFields overrides

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 140 | `store/cart-allowed-fields.spec.ts` | 44 | should honour a middleware allowing extra fields | GET `/store/carts/:id?fields=%2Bregion.created_at` | — | 200; `cart.region.created_at` defined | Middleware allowlist honored. |
| 141 | `store/cart-allowed-fields.spec.ts` | 54 | should still strip fields that were not allowed | GET `/store/carts/:id?fields=%2Bregion.metadata` | — | 200; `cart.region.metadata` undefined | Disallowed fields stripped. |

## 13. Concurrent promotions

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 142 | `store/concurrent-promotions.spec.ts` | 43 | should not create duplicate adjustments when the same promo code is sent concurrently | POST `/store/carts/:id/promotions` × 3 concurrent | `{ promo_codes: ["CONCURRENT_TEST"] }` | ≥1 success; `items[].adjustments.filter(code == "CONCURRENT_TEST").length == 1`, `amount == 500` | No duplicate adjustments. |

## 14. Line-item ownership (DELETE)

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 143 | `store/delete-line-item-ownership.spec.ts` | 123 | should not delete a line item that belongs to another cart | DELETE `/store/carts/:id/line-items/:line_id` | — | 404; `message = "Line item with id: <id> was not found"`; other cart unchanged (`items.length = 2`, `total = 100`) | Cross-cart delete rejected. |
| 144 | `store/delete-line-item-ownership.spec.ts` | 154 | should delete a line item through its own cart and reprice the cart | DELETE `/store/carts/:id/line-items/:line_id` | — | 200; `{ parent: { items.length: 1, total: 100 } }` | Own-cart delete reprices. |

## 15. Cart totals via query.graph

Query: `{ entity: "cart", fields, filters: { id } }`. Returns computed totals alongside scalars.

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 145 | `cart-totals-query.spec.ts` | 52 | returns cart totals when explicit total fields are requested | query.graph | `fields: [id, currency_code, total, subtotal, tax_total, shipping_total, item_subtotal, items.*]` | `total = 30, subtotal = 30, tax_total = 0, shipping_total = 10, item_subtotal = 20, items[0].{quantity: 2, unit_price: 10, total: 20, subtotal: 20}` | Explicit total fields computed. |
| 146 | `cart-totals-query.spec.ts` | 82 | returns cart totals when fields is a bare wildcard ("*") | query.graph | `fields: ["*"]` | `total = 30, subtotal = 30, item_subtotal = 20` | Bare wildcard does not suppress totals. |
| 147 | `cart-totals-query.spec.ts` | 97 | returns cart totals when "*" is combined with explicit total fields | query.graph | `fields: ["*", "total", "subtotal"]` | `total = 30, subtotal = 30` | Combined wildcard works. |
| 148 | `cart-totals-query.spec.ts` | 110 | computes correct cart total when scoped item totals are requested alongside a total | query.graph | `fields: [total, item_subtotal, items.total, items.subtotal, items.product_title]` | `total = 30, item_subtotal = 20, items[0].{total: 20, subtotal: 20, product_title: "Cool Product"}` | Scoped item totals do not under-count cart total. |
| 149 | `cart-totals-query.spec.ts` | 135 | computes correct totals with a partial scoped item selection | query.graph | `fields: [total, item_subtotal, items.quantity, items.total]` | `total = 30, item_subtotal = 20, items[0].{quantity: 2, total: 20}` | Partial scope still computes totals. |

## 16. Workflow hooks and steps

| # | Spec | Line | Name | Method / Path | Request body | Asserted status + fields | Invariant |
|---|---|---|---|---|---|---|---|
| 150 | `store/cart.spec.ts` | 9338 | runs once the cart has its promotion adjustments and tax lines | Hook `refreshCartItemsWorkflow.hooks.afterPromotionsApplied` | — | Hook sees `cart.items[].adjustments[]` and `items[].tax_lines[]` populated | Hook runs after promotions and taxes. |
| 151 | `store/cart.spec.ts` | 9365 | runs on add, update and delete line, cart update and customer transfer | Hook | Add, update, delete line; cart update; customer transfer | Hook called on each; last call's `customer` matches | Hook fires on all cart mutations. |
| 152 | `store/cart.spec.ts` | 9413 | keeps the hook's changes in the totals, tax and payment collection | Hook | — | `items[].adjustments` include hook's custom adjustment; `discount_subtotal = 300, tax_total ≈ 127.86, total = 2685, payment_collection.amount = 2685` | Hook's changes flow into totals. |
| 153 | `store/cart.spec.ts` | 9455 | keeps the breakdown on the line across the next refresh | Hook | — | `items[].metadata = { pricing_breakdown: { custom: 200 } }` | Hook's metadata preserved. |
| 154 | `store/cart.spec.ts` | 9484 | doesn't run when promotion codes change, which removes the hook's adjustments that have a code | Hook | `{ promo_codes: [code] }` | Hook not called; hook's adjustments with a code removed | Hook skipped on promo-code change. |
| 155 | `store/cart.spec.ts` | 9517 | rejects the cart change when the hook throws | Hook | `{ variant_id, quantity }` | 400; `message = "No price available for this customer"`; cart unchanged | Hook error rejects the change. |
| 156 | `store/cart.spec.ts` | 9551 | updateCartsStep - should not call listCarts when data is empty | Workflow step `updateCartsStep([])` | `[]` | `result = []`; `listCarts` not called | Empty input short-circuits. |

---

## Response-shape notes

- **Cart envelope**: `{ cart }`. The cart object contains the default fields listed in `defaultStoreCartFields` (see `query-config.ts`). Allowed extras are in `allowedStoreCartExtraFields`.
- **Line-item delete envelope**: `{ id, object: "line-item", deleted: true, parent: <cart> }`.
- **Complete cart envelope**: `{ type: "order", order }` on success; `{ type: "cart", cart, error: { message, name, type } }` on recoverable workflow error (e.g. payment auth).
- **Promotion skip envelope**: workflow result `skipped_promo_codes: [{ code, reason }]` where `reason ∈ { promotion_limit_exceeded, campaign_budget_exceeded }`.
- **Error envelope**: `{ type: "invalid_data" | "not_allowed" | "conflict", message }`. Specific messages:
  - `"Country with code <code> is not within region <name>"` (400)
  - `"Cannot complete a cart with no items"` (400)
  - `"Cannot complete a cart whose shipping address has no country, as it's required to calculate taxes"` (400)
  - `"Country with code <code> is not within region <name>"` (400)
  - `"No shipping method selected but the cart contains items that require shipping."` (400)
  - `"The cart items require shipping profiles that are not satisfied by the current shipping methods"` (400)
  - `"Cart <id> is already completed."` (400)
  - `"Cart id not found: <id>"` (404)
  - `"Line item with id: <id> was not found"` (404)
  - `"The promotion code <code> is invalid"` (400, `type: invalid_data`)
  - `"Variants with IDs <id> do not have a price"` (400)
  - `"Shipping options with IDs <id> do not have a price"` (400, `type: invalid_data`)
  - `"Shipping Options are invalid for cart."` (400, `type: invalid_data`)
  - `"Promotion usage exceeds the budget limit."` (400, `type: not_allowed`)
  - `"Promotion <code> is not active."` (400, `type: not_allowed`)
  - `"No price available for this customer"` (400, hook rejection)
  - `"Sales channel ID in payload <id> is not associated with the Publishable API Key in the header."` (400, `errors` array)
- **Totals**: minor-unit amounts. `total = subtotal + shipping_total + tax_total - discount_total`. `item_subtotal` is the sum of item prices before tax and shipping.
- **Translations**: when `locale` is set, `items[].product_title`, `items[].product_description`, `items[].variant_title`, `items[].tax_lines[].description`, and `shipping_methods[].name` are translated. Missing translations fall back to originals.
- **Promotions**: `application_method.type ∈ { fixed, percentage }`, `allocation ∈ { each, across }`, `target_type ∈ { items, shipping_methods }`. `apply_to_quantity` and `max_quantity` control per-item and total caps.
- **Price lists**: sale price lists set `unit_price` and `compare_at_unit_price`. Quantity-based price lists re-evaluate on quantity change. Customer-group price lists require customer authentication.
- **Inventory**: `manage_inventory: true` with `allow_backorder: true` allows add without stock. Fractional inventory units are supported. Shared inventory items create reservations on completion.
- **Tax inclusivity**: `is_tax_inclusive` follows the price tier. Tax-inclusive promotions zero the tax-inclusive item total.
- **Payment collection**: `amount` re-syncs on shipping, tax, and promotion changes. `payment_sessions` cleared on tax recalc.
- **Publishable key**: sales channel must be associated with the key. Unscoped keys allow any channel.
- **Concurrent completion**: multiple concurrent `POST /store/carts/:id/complete` calls converge on the same order.
- **Concurrent promotions**: multiple concurrent `POST /store/carts/:id/promotions` with the same code create exactly one adjustment.
- **Workflow hooks**: `refreshCartItemsWorkflow.hooks.afterPromotionsApplied` runs after promotions and taxes are applied. Hook changes flow into totals, tax, and payment collection. Hook errors reject the cart change. Hook does not run on promo-code changes.
- **Query graph**: `query.graph({ entity: "cart", fields, filters })` computes totals alongside scalars. Bare wildcard `"*"` does not suppress totals. Partial scoped item selections still compute totals.
