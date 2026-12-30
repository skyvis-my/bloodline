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
          it("should fail to complete a cart if the promotion's campaign has ended", async () => {
            const product = (
              await api.post(
                `/admin/products`,
                {
                  status: ProductStatus.PUBLISHED,
                  title: "Product for ended campaign",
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
                      sku: "ended-campaign-product-l",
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
                  name: "ENDING-CAMPAIGN",
                  campaign_identifier: "ENDING_CAMPAIGN",
                },
                adminHeaders
              )
            ).data.campaign

            const promotion = (
              await api.post(
                `/admin/promotions`,
                {
                  code: "ENDING_PROMO",
                  type: PromotionType.STANDARD,
                  status: PromotionStatus.ACTIVE,
                  is_automatic: false,
                  application_method: {
                    target_type: "items",
                    type: "fixed",
                    allocation: "across",
                    currency_code: "usd",
                    value: 100,
                  },
                  campaign_id: campaign.id,
                },
                adminHeaders
              )
            ).data.promotion

            const promoCart = (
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

            expect(promoCart.promotions).toEqual([
              expect.objectContaining({ code: promotion.code }),
            ])

            const paymentCollection = (
              await api.post(
                `/store/payment-collections`,
                { cart_id: promoCart.id },
                storeHeaders
              )
            ).data.payment_collection

            await api.post(
              `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
              { provider_id: "pp_system_default" },
              storeHeaders
            )

            await api.post(
              `/admin/campaigns/${campaign.id}`,
              { ends_at: new Date(Date.now() - 1000) },
              adminHeaders
            )

            const response = await api
              .post(`/store/carts/${promoCart.id}/complete`, {}, storeHeaders)
              .catch((e) => e)

            expect(response.response.status).toEqual(400)
            expect(response.response.data).toEqual(
              expect.objectContaining({
                type: "not_allowed",
                message: `Promotion ${promotion.code} is not active.`,
              })
            )

            const [cartAfter, promotionAfter] = await Promise.all([
              api
                .get(`/store/carts/${promoCart.id}`, storeHeaders)
                .then((res) => res.data.cart),
              api
                .get(`/admin/promotions/${promotion.id}`, adminHeaders)
                .then((res) => res.data.promotion),
            ])

            expect(cartAfter.completed_at).toBeNull()
            expect(promotionAfter.used).toEqual(0)
          })
          it("should add a 105 USD tax inclusive promotion (fixed, across, apply_to_quantity=1) for a 105 USD tax inclusive item and logically result in a 0 total with tax 5%", async () => {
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
                    value: 105,
                    apply_to_quantity: 1,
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
                          amount: 105,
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
                  quantity: 1,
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
                discount_total: 105,
                discount_subtotal: 100,
                discount_tax_total: 5,
                original_total: 105,
                total: 0, // 105 - 100 tax excl promotion + 5 promotion tax
                items: expect.arrayContaining([
                  expect.objectContaining({
                    is_tax_inclusive: true,
                    adjustments: expect.arrayContaining([
                      expect.objectContaining({
                        code: taxInclPromotion.code,
                        amount: 105,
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
                      value: 105,
                    }),
                  }),
                ]),
              })
            )
          })
          it("should add a 105 USD tax inclusive promotion (fixed, across, apply_to_quantity=1) for two 105 USD tax inclusive items and logically result in a 105 total with tax 5%", async () => {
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
                    value: 105,
                    apply_to_quantity: 1,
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
                          amount: 105,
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
                  quantity: 2,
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
                discount_total: 105,
                discount_subtotal: 100,
                discount_tax_total: 5,
                original_total: 210,
                total: 105, // 210 - 100 tax excl promotion + 5 promotion tax
                items: expect.arrayContaining([
                  expect.objectContaining({
                    is_tax_inclusive: true,
                    adjustments: expect.arrayContaining([
                      expect.objectContaining({
                        code: taxInclPromotion.code,
                        amount: 105,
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
                      value: 105,
                    }),
                  }),
                ]),
              })
            )
          })
          it("should add a 105 USD tax inclusive promotion (fixed, each, max_quantity=2) for two 105 USD tax inclusive items and logically result in a 0 total with tax 5%", async () => {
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
                    allocation: "each",
                    currency_code: "usd",
                    value: 105,
                    max_quantity: 2,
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
                          amount: 105,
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
                  quantity: 2,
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
                discount_total: 210,
                discount_subtotal: 200,
                discount_tax_total: 10,
                original_total: 210,
                total: 0, // 210 - 200 tax excl promotion + 10 promotion tax
                items: expect.arrayContaining([
                  expect.objectContaining({
                    is_tax_inclusive: true,
                    adjustments: expect.arrayContaining([
                      expect.objectContaining({
                        code: taxInclPromotion.code,
                        amount: 210,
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
                      value: 105,
                    }),
                  }),
                ]),
              })
            )
          })
          it("should add two tax inclusive promotions (50,100) (fixed, across) for two 105 USD tax inclusive items", async () => {
            const taxInclPromotion50 = (
              await api.post(
                `/admin/promotions`,
                {
                  code: "PROMOTION_TAX_INCLUSIVE_50",
                  type: PromotionType.STANDARD,
                  status: PromotionStatus.ACTIVE,
                  is_tax_inclusive: true,
                  application_method: {
                    type: "fixed",
                    target_type: "items",
                    allocation: "across",
                    currency_code: "usd",
                    value: 50,
                  },
                },
                adminHeaders
              )
            ).data.promotion

            const taxInclPromotion100 = (
              await api.post(
                `/admin/promotions`,
                {
                  code: "PROMOTION_TAX_INCLUSIVE_100",
                  type: PromotionType.STANDARD,
                  status: PromotionStatus.ACTIVE,
                  is_tax_inclusive: true,
                  application_method: {
                    type: "fixed",
                    target_type: "items",
                    allocation: "across",
                    currency_code: "usd",
                    value: 100,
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
                          amount: 105,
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
                  quantity: 2,
                },
                storeHeaders
              )
            ).data.cart

            const updated = await api.post(
              `/store/carts/${cart.id}`,
              {
                promo_codes: [
                  taxInclPromotion50.code,
                  taxInclPromotion100.code,
                ],
              },
              storeHeaders
            )

            expect(updated.status).toEqual(200)
            expect(updated.data.cart).toEqual(
              expect.objectContaining({
                discount_total: 150,
                original_total: 210,
                total: 60, // 210 - (100 + 50 tax incl promotion)
                items: expect.arrayContaining([
                  expect.objectContaining({
                    is_tax_inclusive: true,
                    adjustments: expect.arrayContaining([
                      expect.objectContaining({
                        code: taxInclPromotion50.code,
                        amount: 50,
                        is_tax_inclusive: true,
                      }),
                      expect.objectContaining({
                        code: taxInclPromotion100.code,
                        amount: 100,
                        is_tax_inclusive: true,
                      }),
                    ]),
                  }),
                ]),
              })
            )
          })
          it("should verify that reapplying the same promotion code after the cart total has been reduced to zero does not incorrectly remove existing adjustments", async () => {
            const taxInclPromotion = (
              await api.post(
                `/admin/promotions`,
                {
                  code: "PROMOTION_TAX_INCLUSIVE",
                  type: PromotionType.STANDARD,
                  status: PromotionStatus.ACTIVE,
                  is_tax_inclusive: true,
                  application_method: {
                    type: "fixed",
                    target_type: "items",
                    allocation: "across",
                    currency_code: "usd",
                    value: 50,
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
                          amount: 50,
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
                  quantity: 1,
                },
                storeHeaders
              )
            ).data.cart

            const updated = await api.post(
              `/store/carts/${cart.id}`,
              {
                promo_codes: [taxInclPromotion.code],
              },
              storeHeaders
            )

            expect(updated.status).toEqual(200)
            expect(updated.data.cart).toEqual(
              expect.objectContaining({
                discount_total: 50,
                original_total: 50,
                total: 0,
                items: expect.arrayContaining([
                  expect.objectContaining({
                    is_tax_inclusive: true,
                    adjustments: expect.arrayContaining([
                      expect.objectContaining({
                        code: taxInclPromotion.code,
                        amount: 50,
                        is_tax_inclusive: true,
                      }),
                    ]),
                  }),
                ]),
              })
            )

            const updatedAgain = await api.post(
              `/store/carts/${cart.id}`,
              {
                promo_codes: [taxInclPromotion.code],
              },
              storeHeaders
            )

            expect(updatedAgain.status).toEqual(200)
            expect(updatedAgain.data.cart).toEqual(
              expect.objectContaining({
                discount_total: 50,
                original_total: 50,
                total: 0,
                items: expect.arrayContaining([
                  expect.objectContaining({
                    is_tax_inclusive: true,
                    adjustments: expect.arrayContaining([
                      expect.objectContaining({
                        code: taxInclPromotion.code,
                        amount: 50,
                        is_tax_inclusive: true,
                      }),
                    ]),
                  }),
                ]),
              })
            )
          })
          it("should apply promotions to multiple quantity of the same product", async () => {
            const product = (
              await api.post(
                `/admin/products`,
                {
                  title: "Product for free",
                  status: ProductStatus.PUBLISHED,
                  description: "test",
                  options: [
                    {
                      title: "Size",
                      values: ["S"],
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
                          amount: 100,
                          currency_code: "eur",
                        },
                      ],
                    },
                  ],
                },
                adminHeaders
              )
            ).data.product

            const sameProductPromotion = (
              await api.post(
                `/admin/promotions`,
                {
                  code: "SAME_PRODUCT_PROMOTION",
                  type: PromotionType.STANDARD,
                  status: PromotionStatus.ACTIVE,
                  is_tax_inclusive: false,
                  is_automatic: true,
                  application_method: {
                    type: "fixed",
                    target_type: "items",
                    allocation: "each",
                    value: 100,
                    max_quantity: 5,
                    currency_code: "eur",
                    target_rules: [
                      {
                        attribute: "items.product_id",
                        operator: "in",
                        values: [product.id],
                      },
                    ],
                  },
                },
                adminHeaders
              )
            ).data.promotion

            cart = (
              await api.post(
                `/store/carts`,
                {
                  currency_code: "eur",
                  sales_channel_id: salesChannel.id,
                  region_id: noAutomaticRegion.id,
                  shipping_address: shippingAddressData,
                  items: [{ variant_id: product.variants[0].id, quantity: 2 }],
                },
                storeHeadersWithCustomer
              )
            ).data.cart

            expect(cart).toEqual(
              expect.objectContaining({
                discount_total: 200,
                original_total: 200,
                total: 0,
                items: expect.arrayContaining([
                  expect.objectContaining({
                    adjustments: expect.arrayContaining([
                      expect.objectContaining({
                        code: sameProductPromotion.code,
                        amount: 200,
                      }),
                    ]),
                  }),
                ]),
                promotions: expect.arrayContaining([
                  expect.objectContaining({
                    code: sameProductPromotion.code,
                  }),
                ]),
              })
            )
          })
        it("should add promotions and refresh payment collection", async () => {
          cart = (
            await api.post(
              `/store/carts`,
              {
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                shipping_address: shippingAddressData,
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
              },
              storeHeaders
            )
          ).data.cart

          const paymentCollection = (
            await api.post(
              `/store/payment-collections`,
              { cart_id: cart.id },
              storeHeaders
            )
          ).data.payment_collection

          await api.post(
            `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
            { provider_id: "pp_system_default" },
            storeHeaders
          )

          cart = (await api.get(`/store/carts/${cart.id}`, storeHeaders)).data
            .cart
          expect(cart.total).toEqual(1500)
          expect(cart.payment_collection.amount).toEqual(1500)

          const cartAfterPromotion = (
            await api.post(
              `/store/carts/${cart.id}/promotions`,
              { promo_codes: [promotion.code] },
              storeHeaders
            )
          ).data.cart

          expect(cartAfterPromotion).toEqual(
            expect.objectContaining({
              id: cart.id,
              total: 1395,
              discount_total: 105,
              payment_collection: expect.objectContaining({
                amount: 1395,
              }),
              items: expect.arrayContaining([
                expect.objectContaining({
                  adjustments: expect.arrayContaining([
                    expect.objectContaining({
                      code: "PROMOTION_APPLIED",
                      promotion_id: promotion.id,
                      amount: 100,
                    }),
                  ]),
                }),
              ]),
            })
          )
        })
          it("should apply the promotion to the targeted customer's cart", async () => {
            const customerCart = await createCart(storeHeadersWithCustomer)

            const updatedCart = (
              await api.post(
                `/store/carts/${customerCart.id}/promotions`,
                { promo_codes: [customerPromotion.code] },
                storeHeadersWithCustomer
              )
            ).data.cart

            expect(updatedCart.discount_total).toEqual(105)
            expect(updatedCart.items[0].adjustments).toEqual([
              expect.objectContaining({
                code: "CUSTOMER_ONLY",
                promotion_id: customerPromotion.id,
                amount: 100,
              }),
            ])
          })
          it("should not apply the promotion to another customer's cart", async () => {
            const otherCustomer = await createAuthenticatedCustomer(
              api,
              storeHeaders,
              { email: "pepper@stark-industries.com" }
            )
            const otherHeaders = {
              headers: {
                ...storeHeaders.headers,
                authorization: `Bearer ${otherCustomer.jwt}`,
              },
            }
            const otherCart = await createCart(otherHeaders)

            const updatedCart = (
              await api.post(
                `/store/carts/${otherCart.id}/promotions`,
                { promo_codes: [customerPromotion.code] },
                otherHeaders
              )
            ).data.cart

            expect(updatedCart.discount_total).toEqual(0)
            expect(updatedCart.items[0].adjustments).toEqual([])
          })
        it("should remove promotions and recalculate payment_collection amount", async () => {
          cart = (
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
              storeHeaders
            )
          ).data.cart

          const paymentCollection = await api
            .post(
              `/store/payment-collections`,
              { cart_id: cart.id },
              storeHeaders
            )
            .then((response) => response.data.payment_collection)

          await api.post(
            `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
            { provider_id: "pp_system_default" },
            storeHeaders
          )

          cart = (await api.get(`/store/carts/${cart.id}`, storeHeaders)).data
            .cart

          expect(cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              total: 1395,
              discount_total: 105,
              payment_collection: expect.objectContaining({
                amount: 1395,
              }),
              items: expect.arrayContaining([
                expect.objectContaining({
                  adjustments: expect.arrayContaining([
                    expect.objectContaining({
                      code: "PROMOTION_APPLIED",
                      promotion_id: promotion.id,
                      amount: 100,
                    }),
                  ]),
                }),
              ]),
            })
          )

          const cartAfterDeletion = await api
            .delete(`/store/carts/${cart.id}/promotions`, {
              data: { promo_codes: [promotion.code] },
              ...storeHeaders,
            })
            .then((response) => response.data.cart)

          expect(cartAfterDeletion).toEqual(
            expect.objectContaining({
              id: cart.id,
              total: 1500,
              discount_total: 0,
              payment_collection: expect.objectContaining({
                amount: 1500,
              }),
              items: expect.arrayContaining([
                expect.objectContaining({
                  adjustments: [],
                }),
              ]),
            })
          )
        })
}
