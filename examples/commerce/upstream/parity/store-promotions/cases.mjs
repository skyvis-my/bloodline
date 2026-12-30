import {it as test} from "node:test"
import {expect} from "expect"

const ProductStatus = {PUBLISHED: "published"}
const PromotionType = {STANDARD: "standard"}
const PromotionStatus = {ACTIVE: "active", INACTIVE: "inactive"}
const PromotionRuleOperator = {IN: "in"}

export function cases({api, adminHeaders, storeHeaders: defaultStoreHeaders, storeHeadersWithCustomer, region,
  noAutomaticRegion, salesChannel, shippingProfile, shippingAddressData, product, customer,
  shippingOption, createAuthenticatedCustomer, createCart, createCartWithShippingMethod, prepare}) {
  let cart, promotion, percentagePromotion, customerPromotion, storeHeaders
  let ordinal = 0
  function it(title, body) {
    const index = ordinal++
    test(title, async () => {
      const setup = await prepare(index)
      cart = setup.cart
      promotion = setup.promotion
      percentagePromotion = setup.percentagePromotion
      customerPromotion = setup.customerPromotion
      storeHeaders = setup.storeHeaders ?? defaultStoreHeaders
      await body()
    })
  }
          it("should fail to complete a cart if that would exceed the promotion limit", async () => {
            const product = (
              await api.post(
                `/admin/products`,
                {
                  status: ProductStatus.PUBLISHED,
                  title: "Product for camapign",
                  description: "test",
                  options: [
                    {
                      title: "Type",
                      values: ["L"],
                    },
                  ],
                  variants: [
                    {
                      title: "L",
                      sku: "campaign-product-l",
                      options: {
                        Type: "L",
                      },
                      manage_inventory: false,
                      prices: [
                        {
                          amount: 300,
                          currency_code: "usd",
                        },
                      ],
                    },
                  ],
                },
                adminHeaders
              )
            ).data.product

            const campaign = (
              await api.post(
                `/admin/campaigns`,
                {
                  name: "TEST-1",
                  budget: {
                    type: "spend",
                    currency_code: "usd",
                    limit: 100, // -> promotions value can't exceed 100$
                  },
                  campaign_identifier: "PROMO_CAMPAIGN",
                },
                adminHeaders
              )
            ).data.campaign

            const promotion = (
              await api
                .post(
                  `/admin/promotions`,
                  {
                    code: "TEST_PROMO",
                    type: PromotionType.STANDARD,
                    status: PromotionStatus.ACTIVE,
                    is_automatic: false,
                    is_tax_inclusive: true,
                    application_method: {
                      target_type: "items",
                      type: "fixed",
                      allocation: "across",
                      currency_code: "usd",
                      value: 100, // -> promotion applies 100$ fixed discount on the entire order
                    },
                    campaign_id: campaign.id,
                  },
                  adminHeaders
                )
                .catch((e) => console.log(e))
            ).data.promotion

            const cart1 = (
              await api.post(
                `/store/carts`,
                {
                  currency_code: "usd",
                  sales_channel_id: salesChannel.id,
                  region_id: region.id,
                  shipping_address: shippingAddressData,
                  items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                  promo_codes: [promotion.code],
                },
                storeHeadersWithCustomer
              )
            ).data.cart

            expect(cart1).toEqual(
              expect.objectContaining({
                promotions: [
                  expect.objectContaining({
                    code: promotion.code,
                  }),
                ],
              })
            )

            const cart2 = (
              await api.post(
                `/store/carts`,
                {
                  currency_code: "usd",
                  sales_channel_id: salesChannel.id,
                  region_id: region.id,
                  shipping_address: shippingAddressData,
                  items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                  promo_codes: [promotion.code],
                },
                storeHeadersWithCustomer
              )
            ).data.cart

            expect(cart2).toEqual(
              expect.objectContaining({
                promotions: [
                  expect.objectContaining({
                    code: promotion.code,
                  }),
                ],
              })
            )

            /**
             * At this point both carts have the same promotion applied successfully
             */

            const paymentCollection1 = (
              await api.post(
                `/store/payment-collections`,
                { cart_id: cart1.id },
                storeHeaders
              )
            ).data.payment_collection

            await api.post(
              `/store/payment-collections/${paymentCollection1.id}/payment-sessions`,
              { provider_id: "pp_system_default" },
              storeHeaders
            )

            const order1 = (
              await api.post(
                `/store/carts/${cart1.id}/complete`,
                {},
                storeHeaders
              )
            ).data.order

            expect(order1).toEqual(
              expect.objectContaining({ discount_total: 100 })
            )

            let campaignAfter = (
              await api.get(
                `/admin/campaigns/${campaign.id}?fields=budget.*`,
                adminHeaders
              )
            ).data.campaign

            expect(campaignAfter).toEqual(
              expect.objectContaining({
                budget: expect.objectContaining({
                  used: 100,
                  limit: 100,
                }),
              })
            )

            const paymentCollection2 = (
              await api.post(
                `/store/payment-collections`,
                { cart_id: cart2.id },
                storeHeaders
              )
            ).data.payment_collection

            await api.post(
              `/store/payment-collections/${paymentCollection2.id}/payment-sessions`,
              { provider_id: "pp_system_default" },
              storeHeaders
            )

            const response2 = await api
              .post(`/store/carts/${cart2.id}/complete`, {}, storeHeaders)
              .catch((e) => e)

            expect(response2.response.status).toEqual(400)
            expect(response2.response.data).toEqual(
              expect.objectContaining({
                type: "not_allowed",
                message: "Promotion usage exceeds the budget limit.",
              })
            )

            campaignAfter = (
              await api.get(
                `/admin/campaigns/${campaign.id}?fields=budget.*`,
                adminHeaders
              )
            ).data.campaign

            expect(campaignAfter).toEqual(
              expect.objectContaining({
                budget: expect.objectContaining({
                  used: 100,
                  limit: 100,
                }),
              })
            )
          })
          it("should add a 1500 USD tax inclusive promotion (fixed, across) for 50x 29,95 USD tax inclusive items and logically result in a 0 total with tax 5%", async () => {
            const taxInclPromotion = (
              await api.post(
                `/admin/promotions`,
                {
                  code: "PROMOTION_TAX_INCLUSIVE",
                  type: PromotionType.STANDARD,
                  status: PromotionStatus.ACTIVE,
                  is_tax_inclusive: true, // Here we apply a tax inclusive promotion to a tax inclusive item in a way that the total SHOULD be 0
                  application_method: {
                    type: "fixed",
                    target_type: "items",
                    allocation: "across",
                    currency_code: "usd",
                    value: 1500,
                  },
                },
                adminHeaders
              )
            ).data.promotion

            const product = (
              await api.post(
                `/admin/products`,
                {
                  title: "Product for free",
                  description: "test",
                  status: ProductStatus.PUBLISHED,
                  options: [
                    {
                      title: "Size",
                      values: ["S", "M", "L", "XL"],
                    },
                  ],
                  variants: [
                    {
                      title: "S / Black",
                      sku: "special-shirt",
                      options: {
                        Size: "S",
                      },
                      manage_inventory: false,
                      prices: [
                        {
                          amount: 29.95,
                          currency_code: "usd",
                        },
                      ],
                    },
                  ],
                },
                adminHeaders
              )
            ).data.product

            cart = (
              await api.post(
                `/store/carts`,
                {
                  currency_code: "usd",
                  sales_channel_id: salesChannel.id,
                  region_id: region.id,
                  shipping_address: shippingAddressData,
                },
                storeHeadersWithCustomer
              )
            ).data.cart

            cart = (
              await api.post(
                `/store/carts/${cart.id}/line-items`,
                {
                  variant_id: product.variants[0].id,
                  quantity: 50,
                },
                storeHeaders
              )
            ).data.cart

            const updated = await api.post(
              `/store/carts/${cart.id}`,
              { promo_codes: [taxInclPromotion.code] },
              storeHeaders
            )

            expect(updated.status).toEqual(200)
            expect(updated.data.cart).toEqual(
              expect.objectContaining({
                discount_total: 1497.5,
                original_total: 1497.5,
                total: 0,
                items: expect.arrayContaining([
                  expect.objectContaining({
                    is_tax_inclusive: true,
                    adjustments: expect.arrayContaining([
                      expect.objectContaining({
                        code: taxInclPromotion.code,
                        amount: 1497.5,
                        is_tax_inclusive: true,
                      }),
                    ]),
                  }),
                ]),
                promotions: expect.arrayContaining([
                  expect.objectContaining({
                    code: "PROMOTION_TAX_INCLUSIVE",
                    is_tax_inclusive: true,
                    application_method: expect.objectContaining({
                      value: 1500,
                    }),
                  }),
                ]),
              })
            )
          })
          it("should not apply the promotion to a guest cart", async () => {
            const guestCart = await createCart(storeHeaders)

            const updatedCart = (
              await api.post(
                `/store/carts/${guestCart.id}/promotions`,
                { promo_codes: [customerPromotion.code] },
                storeHeaders
              )
            ).data.cart

            expect(updatedCart.discount_total).toEqual(0)
            expect(updatedCart.items[0].adjustments).toEqual([])
          })
}
