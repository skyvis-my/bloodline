# Store API parity inventory

The [native contract run](COVERAGE.md#native-http-contracts) exercises 231 declarations across 23 Store specs. Native and historical selections overlap.

The [source checker](../upstream/check.mjs) counts literal test declarations under each feature’s Store directory at [Medusa 2.25.6](https://github.com/medusajs/medusa/tree/099ee0fc6e36300f7b5d654fbfd157ab573014e9/integration-tests/http/__tests__). Legacy counts describe the historical comparison suite. Native links identify related HTTP checks. They do not establish equivalent behavior.

| Medusa Store spec | Declarations | Selected legacy bodies | Native bodies | Native HTTP check / gap |
|---|---:|---:|---:|---|
| `cart/store/cart-allowed-fields.spec.ts` | 2 | 2 | 2 | [cart.blood](../native/http/cart.blood): cart field access; partial native contract |
| `cart/store/cart-tax-data.spec.ts` | 1 | 0 | 1 | [Cart tax data](../upstream/parity/store-cart-tax-data/) checks provider identity and the saved tax breakdown. |
| `cart/store/cart-translation.spec.ts` | 17 | 0 | 17 | [Cart translations](../upstream/parity/store-cart-translation/) cover product, variant, tax and shipping labels, locale changes and fallback. |
| `cart/store/cart.spec.ts` | 128 | 14 | 60 | [Cart creation and updates](../upstream/parity/store-carts/), [coupon and shipping adjustments](../upstream/parity/store-coupons/), [promotion eligibility, stacking and payment refresh](../upstream/parity/store-promotion-lifecycle/), [quantity and group prices](../upstream/parity/store-lines/), metadata, scope and [customer linking](../upstream/parity/store-cart-customer/). Promotion and shared-stock checkout gaps remain. |
| `cart/store/concurrent-promotions.spec.ts` | 1 | 0 | 1 | [Three concurrent applications](../upstream/parity/store-concurrent-promotions/) produce one adjustment on the same cart. A separate [local checkout test](../upstream/parity/promotion-limit/run.test.mjs) races two carts for one redemption and checks that replay preserves the winning order and usage count. |
| `cart/store/delete-line-item-ownership.spec.ts` | 2 | 2 | 2 | [Cross-cart rejection and buy-get repricing](../upstream/native/ownership.test.mjs) |
| `collection/store/collection.spec.ts` | 6 | 6 | 6 | [Collection reads and publication](../upstream/native/visibility.test.mjs) |
| `customer/store/customer.spec.ts` | 15 | 2 | 2 | [profile.blood](../native/http/profile.blood): customer profile; 13 declarations unrepresented |
| `loyalty/store/carts.spec.ts` | 25 | 0 | 0 | No matching legacy evidence; loyalty cart behavior gap |
| `loyalty/store/gift-cards.spec.ts` | 3 | 0 | 0 | No matching legacy evidence; gift card behavior gap |
| `loyalty/store/orders.spec.ts` | 2 | 0 | 0 | No matching legacy evidence; loyalty order behavior gap |
| `loyalty/store/store-credit-accounts.spec.ts` | 5 | 0 | 0 | [Credit checks](../native/http/support.blood) cover native credit access |
| `order/store/order.spec.ts` | 6 | 0 | 3 | [Order list and detail](../upstream/parity/store-orders/). The native detail route requires an owner. Three additional owner checks are counted separately. |
| `order/store/returns.spec.ts` | 3 | 0 | 3 | [Itemized returns](../upstream/parity/store-returns/) cover reason, quantity and return shipping. |
| `payment-collection/store/account-holder.spec.ts` | 2 | 0 | 0 | No matching legacy evidence; account-holder behavior gap |
| `payment-collection/store/payment-session-region.spec.ts` | 3 | 3 | 3 | [Session and checkout provider eligibility](../upstream/native/payment-regions.test.mjs) |
| `payment-collection/store/replace-payment-session.spec.ts` | 9 | 9 | 1 | [Pending session replacement](../upstream/payments/pending-replacement.mjs). Other cases require payment or locking services. |
| `payment-collection/store/update-payment-session.spec.ts` | 6 | 6 | 4 | [Client data updates](../upstream/payments/client-updates.mjs), collection scope and invalid input. Two cases require provider authorization. |
| `payment/store/pending-authorization.spec.ts` | 11 | 4 | 0 | [Provider payment](../native/http/provider_payment.blood) covers the native provider flow |
| `product-category/store/product-category.spec.ts` | 11 | 11 | 11 | [Category lookup and child visibility](../upstream/native/visibility.test.mjs) |
| `product-tag/store/product-tag.spec.ts` | 9 | 9 | 9 | [Tag lookup and publication](../upstream/native/visibility.test.mjs) |
| `product-type/store/product-type.spec.ts` | 8 | 8 | 8 | [Type lookup and publication](../upstream/native/visibility.test.mjs) |
| `product-variant/store/product-variant.spec.ts` | 8 | 8 | 8 | [Scoped discovery, regional price and inventory](../upstream/native/variants.test.mjs) |
| `product/store/product.spec.ts` | 78 | 8 | 72 | [Store discovery](../upstream/parity/store-products/) covers filters, visibility, ranking, field selection, regional prices and customer group sales and overrides. [Tax pricing](../upstream/parity/store-product-taxes/) covers price preferences, cart addresses and country context. Inventory cases remain. |
| `region/store/region.spec.ts` | 1 | 1 | 1 | [discovery.blood](../native/http/discovery.blood): region selection surface; partial |
| `shipping-option/store/shipping-option-calculated.spec.ts` | 12 | 0 | 8 | [Calculated shipping](../upstream/parity/store-shipping-calculated/) covers regional rates, per-profile totals, combined selection and promotion updates. Four workflow hook and spy cases remain. |
| `shipping-option/store/shipping-option-translation.spec.ts` | 3 | 0 | 3 | [Shipping labels](../upstream/parity/store-shipping-translation/) follow the cart locale and fall back to the original name. |
| `shipping-option/store/shipping-option.spec.ts` | 4 | 0 | 4 | [Shipping options](../upstream/parity/store-shipping/) cover flat rates, thresholds and pickup availability. Pickup checkout remains separate. |
| `store/store/locale.spec.ts` | 2 | 2 | 2 | [support.blood](../native/http/support.blood): locale listing; partial |

## Totals

The five [customer linking cases](../upstream/parity/store-cart-customer/) use the original request bodies and assertions. The fixture creates a cart under the shopper's session with no linked customer. Medusa's fixture creates it anonymously. These checks do not establish transfer across anonymous and signed-in sessions.

- **231** native HTTP declarations across **23** specs. The four [customer address cases](../upstream/native/addresses.json) come from module tests and are counted separately.
- **29** Store-scope spec files, **383** literal declarations.
- **95** selected legacy bodies across **16** specs; **288** declarations have no selected legacy body.

Run `node examples/commerce/upstream/check.mjs "$MEDUSA_ROOT"` with a Git clone containing the [pinned commit](../upstream/sources.json).

## Reproduce outstanding cart cases

Run this diagnostic from the repository root. Its cases are excluded from the counts above.

```sh
sh examples/commerce/run.sh contracts store-promotions
```

Three promotion cases remain outside the regular suite. The campaign limit case tries to place its first order without a version or idempotency key. The fractional amount case posts 29.95 where native product creation expects integer minor units. The guest targeting case uses a publishable key without a shopper identity.

The [promotion lifecycle suite](../upstream/parity/store-promotion-lifecycle/) covers 11 declarations. Its fixture explicitly links authenticated customers through the native cart customer endpoint. It releases the repeated SKU after each case through the Admin variant endpoint. Adding or removing a promotion on an unquoted pending payment creates a new collection for the new cart version. A [local check](../upstream/native/cart.test.mjs) verifies the previous collection refuses new sessions and the replacement requires fresh provider selection.

The four [line-item cases](../upstream/parity/store-lines/) run in the regular suite. They exercise missing prices, quantity tiers, tax-inclusive totals and a customer group sale. Nested variants created through Admin product creation now use minor units for both base and price-list amounts. Existing variants retain the previous price-list convention. The fixture uses a US default rate for the California address and does not verify province-specific rate precedence.
