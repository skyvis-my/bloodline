// Native Store shipping-quoting contract slice. Each body below is a byte-exact copy of the
// Medusa spec at commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9, pinned in calculation.ranges.json and
// verified against the git objects by source-check.mjs in this folder. Do not edit the pinned
// region: calculation.test.mjs supplies every free identifier used below and owns all fixture
// setup and teardown through the native Admin and Store routes.
//
// These four bodies are the only unpinned store declarations in the tree that quote a shipping
// option through POST /store/carts/:id/shipping-methods. They come from the
// "POST /store/carts/:id/line-items" cluster of integration-tests/http/__tests__/cart/store/cart.spec.ts.
// The other store quoting suites are already pinned: all four declarations of
// shipping-option/store/shipping-option.spec.ts by ../../parity/store-shipping, all three of
// shipping-option/store/shipping-option-translation.spec.ts by ../../parity/store-shipping-translation,
// and eight of the twelve of shipping-option/store/shipping-option-calculated.spec.ts by
// ../../parity/store-shipping-calculated. The four that remain there (832, 918, 940, 970) need a carrier
// provider, a workflow hook or a container spy, and the native calculate route answers a request
// body that carries anything besides cart_id with 400, so they are left out rather than adapted.
import {beforeEach, it} from "node:test"
import {expect} from "expect"

// The missing-price case assigns a new cart. Restore the fixture before each body.
let cart
export function cases(deps) {
  beforeEach(() => { cart = deps.cart })
  register(deps)
}

function register({api, product, salesChannel, shippingOption, noAutomaticRegion, storeHeaders, storeHeadersWithCustomer}) {
          it("should update shipping method amount when cart totals change", async () => {
            let response = await api.post(
              `/store/carts/${cart.id}/shipping-methods`,
              { option_id: shippingOption.id },
              storeHeaders
            )

            expect(response.data.cart).toEqual(
              expect.objectContaining({
                id: cart.id,
                shipping_methods: expect.arrayContaining([
                  expect.objectContaining({
                    shipping_option_id: shippingOption.id,
                    amount: 1000,
                    is_tax_inclusive: true,
                  }),
                ]),
              })
            )

            response = await api.post(
              `/store/carts/${cart.id}/line-items`,
              {
                variant_id: product.variants[0].id,
                quantity: 100,
              },
              storeHeaders
            )

            expect(response.data.cart).toEqual(
              expect.objectContaining({
                id: cart.id,
                shipping_methods: expect.arrayContaining([
                  expect.objectContaining({
                    shipping_option_id: shippingOption.id,
                    amount: 0,
                    is_tax_inclusive: true,
                  }),
                ]),
              })
            )
          })
          it("should remove shipping methods when they are no longer valid for the cart", async () => {
            let response = await api.post(
              `/store/carts/${cart.id}/shipping-methods`,
              { option_id: shippingOption.id },
              storeHeaders
            )

            expect(response.data.cart).toEqual(
              expect.objectContaining({
                id: cart.id,
                shipping_methods: expect.arrayContaining([
                  expect.objectContaining({
                    shipping_option_id: shippingOption.id,
                    amount: 1000,
                    is_tax_inclusive: true,
                  }),
                ]),
              })
            )

            response = await api.post(
              `/store/carts/${cart.id}`,
              { region_id: noAutomaticRegion.id },
              storeHeaders
            )

            expect(response.data.cart).toEqual(
              expect.objectContaining({
                id: cart.id,
                shipping_methods: expect.arrayContaining([]),
              })
            )
          })
        it("should throw when prices are not setup for shipping option", async () => {
          // Use the eur region so the cart currency matches its region, while
          // the shipping option (priced only in usd) still has no price in the
          // cart's currency.
          cart = (
            await api.post(
              `/store/carts?fields=+total`,
              {
                currency_code: "eur",
                sales_channel_id: salesChannel.id,
                region_id: noAutomaticRegion.id,
                items: [{ variant_id: product.variants[0].id, quantity: 5 }],
              },
              storeHeadersWithCustomer
            )
          ).data.cart

          const { response } = await api
            .post(
              `/store/carts/${cart.id}/shipping-methods`,
              { option_id: shippingOption.id },
              storeHeaders
            )
            .catch((e) => e)

          expect(response.data).toEqual({
            type: "invalid_data",
            message: `Shipping options with IDs ${shippingOption.id} do not have a price`,
          })
        })
        it("should throw when shipping option id is not found", async () => {
          const { response } = await api
            .post(
              `/store/carts/${cart.id}/shipping-methods`,
              { option_id: "does-not-exist" },
              storeHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          expect(response.data).toEqual({
            type: "invalid_data",
            message: "Shipping Options are invalid for cart.",
          })
        })
}
