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
        it("should remove promotions when promotion is no longer in active state", async () => {
          const responseBeforePromotionUpdate = await api.post(
            `/store/carts/${cart.id}/line-items`,
            {
              variant_id: product.variants[0].id,
              quantity: 1,
            },
            storeHeaders
          )

          expect(responseBeforePromotionUpdate.data.cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              items: expect.arrayContaining([
                expect.objectContaining({
                  adjustments: expect.arrayContaining([
                    expect.objectContaining({
                      id: expect.any(String),
                      code: "PROMOTION_APPLIED",
                      promotion_id: promotion.id,
                      amount: 100,
                    }),
                  ]),
                }),
              ]),
            })
          )

          await api.post(
            `/admin/promotions/${promotion.id}`,
            { status: PromotionStatus.INACTIVE },
            adminHeaders
          )

          const responseAfterPromotionUpdate = await api.post(
            `/store/carts/${cart.id}/line-items`,
            {
              variant_id: product.variants[0].id,
              quantity: 1,
            },
            storeHeaders
          )

          expect(responseAfterPromotionUpdate.status).toEqual(200)
          expect(responseAfterPromotionUpdate.data.cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              items: expect.arrayContaining([
                expect.objectContaining({
                  adjustments: [],
                }),
                expect.objectContaining({
                  adjustments: [],
                }),
              ]),
            })
          )
        })
            it("should price shipping on the discounted item total when quantity increases", async () => {
              const cartWithShipping = await createCartWithShippingMethod(5)

              expect(cartWithShipping).toEqual(
                expect.objectContaining({
                  item_total: expect.closeTo(3750),
                  shipping_methods: [
                    expect.objectContaining({
                      shipping_option_id: shippingOption.id,
                      amount: 1000,
                    }),
                  ],
                })
              )

              // Stale adjustment would give 9000 - 3750 = 5250, above the free-shipping threshold
              const response = await api.post(
                `/store/carts/${cartWithShipping.id}/line-items/${cartWithShipping.items[0].id}`,
                { quantity: 6 },
                storeHeaders
              )

              expect(response.data.cart).toEqual(
                expect.objectContaining({
                  item_total: expect.closeTo(4500),
                  shipping_methods: [
                    expect.objectContaining({
                      shipping_option_id: shippingOption.id,
                      amount: 1000,
                    }),
                  ],
                })
              )
            })
            it("should price shipping on the discounted item total when quantity decreases", async () => {
              const cartWithShipping = await createCartWithShippingMethod(8)

              expect(cartWithShipping).toEqual(
                expect.objectContaining({
                  item_total: expect.closeTo(6000),
                  shipping_methods: [
                    expect.objectContaining({
                      shipping_option_id: shippingOption.id,
                      amount: 0,
                    }),
                  ],
                })
              )

              // Stale adjustment would give 10500 - 6000 = 4500, below the free-shipping threshold
              const response = await api.post(
                `/store/carts/${cartWithShipping.id}/line-items/${cartWithShipping.items[0].id}`,
                { quantity: 7 },
                storeHeaders
              )

              expect(response.data.cart).toEqual(
                expect.objectContaining({
                  item_total: expect.closeTo(5250),
                  shipping_methods: [
                    expect.objectContaining({
                      shipping_option_id: shippingOption.id,
                      amount: 0,
                    }),
                  ],
                })
              )
            })
            it("should price shipping on the discounted item total when a promotion code is applied", async () => {
              const cartWithShipping = await createCartWithShippingMethod(5, [])

              expect(cartWithShipping).toEqual(
                expect.objectContaining({
                  item_total: expect.closeTo(7500),
                  shipping_methods: [
                    expect.objectContaining({
                      shipping_option_id: shippingOption.id,
                      amount: 0,
                    }),
                  ],
                })
              )

              const response = await api.post(
                `/store/carts/${cartWithShipping.id}/promotions`,
                { promo_codes: [percentagePromotion.code] },
                storeHeaders
              )

              expect(response.data.cart).toEqual(
                expect.objectContaining({
                  item_total: expect.closeTo(3750),
                  shipping_methods: [
                    expect.objectContaining({
                      shipping_option_id: shippingOption.id,
                      amount: 1000,
                    }),
                  ],
                })
              )
            })
        it("should update a cart with promo codes with a replace action", async () => {
          const newPromotion = (
            await api.post(
              `/admin/promotions`,
              {
                code: "PROMOTION_TEST",
                type: PromotionType.STANDARD,
                status: PromotionStatus.ACTIVE,
                application_method: {
                  type: "fixed",
                  target_type: "items",
                  allocation: "across",
                  currency_code: "usd",
                  value: 1000,
                  apply_to_quantity: 1,
                  target_rules: [
                    {
                      attribute: "items.product_id",
                      operator: PromotionRuleOperator.IN,
                      values: [product.id],
                    },
                  ],
                },
              },
              adminHeaders
            )
          ).data.promotion

          await api.post(
            `/store/carts/${cart.id}/line-items`,
            {
              variant_id: product.variants[0].id,
              quantity: 1,
            },
            storeHeaders
          )

          // Should remove earlier adjustments from other promocodes
          let updated = await api.post(
            `/store/carts/${cart.id}`,
            { promo_codes: [newPromotion.code] },
            storeHeaders
          )

          expect(updated.status).toEqual(200)
          expect(updated.data.cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              items: [
                expect.objectContaining({
                  adjustments: [
                    expect.objectContaining({
                      code: newPromotion.code,
                    }),
                  ],
                }),
              ],
            })
          )

          // Should remove all adjustments from other promo codes
          updated = await api.post(
            `/store/carts/${cart.id}`,
            { promo_codes: [] },
            storeHeaders
          )

          expect(updated.status).toEqual(200)
          expect(updated.data.cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              items: [
                expect.objectContaining({
                  adjustments: [],
                }),
              ],
            })
          )
        })
        it("should not add a promotion that belongs to a different currency than the cart", async () => {
          const newPromotion = (
            await api.post(
              `/admin/promotions`,
              {
                code: "PROMOTION_TEST",
                type: PromotionType.STANDARD,
                status: PromotionStatus.ACTIVE,
                application_method: {
                  type: "fixed",
                  target_type: "items",
                  allocation: "across",
                  // Set for EUR currency, different from USD Currency of the cart
                  currency_code: "eur",
                  value: 1000,
                  apply_to_quantity: 1,
                },
              },
              adminHeaders
            )
          ).data.promotion

          await api.post(
            `/store/carts/${cart.id}/line-items`,
            {
              variant_id: product.variants[0].id,
              quantity: 1,
            },
            storeHeaders
          )

          const updated = await api.post(
            `/store/carts/${cart.id}`,
            { promo_codes: [newPromotion.code] },
            storeHeaders
          )

          expect(updated.status).toEqual(200)
          expect(updated.data.cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              items: [
                expect.objectContaining({
                  adjustments: [],
                }),
              ],
            })
          )
        })
          it("should throw an error when adding a promotion that does not exist", async () => {
            const invalidPromoCode = "SOME_INVALID_PROMO_CODE"

            const { response } = await api
              .post(
                `/store/carts/${cart.id}/promotions`,
                { promo_codes: [invalidPromoCode] },
                storeHeaders
              )
              .catch((e) => e)

            expect(response.status).toEqual(400)
            expect(response.data.type).toEqual("invalid_data")
            expect(response.data.message).toEqual(
              `The promotion code ${invalidPromoCode} is invalid`
            )
          })
          it("should remove promotion adjustments when promotion is deleted", async () => {
            const cartBeforeRemovingPromotion = (
              await api.get(`/store/carts/${cart.id}`, storeHeaders)
            ).data.cart

            expect(cartBeforeRemovingPromotion).toEqual(
              expect.objectContaining({
                id: cart.id,
                items: expect.arrayContaining([
                  expect.objectContaining({
                    adjustments: expect.arrayContaining([
                      expect.objectContaining({
                        id: expect.any(String),
                        code: "PROMOTION_APPLIED",
                        promotion_id: promotion.id,
                        amount: 100,
                      }),
                    ]),
                  }),
                ]),
              })
            )

            await api.delete(`/admin/promotions/${promotion.id}`, adminHeaders)

            const response = await api.post(
              `/store/carts/${cart.id}`,
              {
                email: "test@test.com",
              },
              storeHeaders
            )

            expect(response.status).toEqual(200)
            expect(response.data.cart).toEqual(
              expect.objectContaining({
                id: cart.id,
                items: expect.arrayContaining([
                  expect.objectContaining({
                    adjustments: [],
                  }),
                ]),
              })
            )
          })
            it("should apply a percentage promotion to a cart", async () => {
              const percentagePromotion = (
                await api.post(
                  `/admin/promotions`,
                  {
                    code: "PERCENTAGE_PROMOTION",
                    type: PromotionType.STANDARD,
                    status: PromotionStatus.ACTIVE,
                    is_automatic: false,
                    application_method: {
                      type: "percentage",
                      target_type: "items",
                      allocation: "each",
                      value: 100,
                      max_quantity: 1,
                      currency_code: "usd",
                      target_rules: [],
                    },
                  },
                  adminHeaders
                )
              ).data.promotion

              cart = (
                await api.post(
                  `/store/carts`,
                  {
                    currency_code: "usd",
                    sales_channel_id: salesChannel.id,
                    region_id: region.id,
                    shipping_address: shippingAddressData,
                    items: [
                      { variant_id: product.variants[0].id, quantity: 1 },
                    ],
                  },
                  storeHeadersWithCustomer
                )
              ).data.cart

              const updated = await api.post(
                `/store/carts/${cart.id}`,
                {
                  promo_codes: [percentagePromotion.code],
                },
                storeHeadersWithCustomer
              )

              expect(updated.status).toEqual(200)
              expect(updated.data.cart).toEqual(
                expect.objectContaining({
                  items: expect.arrayContaining([
                    expect.objectContaining({
                      adjustments: expect.arrayContaining([
                        expect.objectContaining({
                          code: percentagePromotion.code,
                        }),
                      ]),
                    }),
                  ]),
                })
              )
            })
            it("should not apply a percentage promotion to a cart if cart currency is not the same as the promotion currency", async () => {
              const percentagePromotion = (
                await api.post(
                  `/admin/promotions`,
                  {
                    code: "PERCENTAGE_PROMOTION",
                    type: PromotionType.STANDARD,
                    status: PromotionStatus.ACTIVE,
                    is_automatic: false,
                    application_method: {
                      type: "percentage",
                      target_type: "items",
                      allocation: "each",
                      value: 100,
                      max_quantity: 1,
                      currency_code: "eur",
                      target_rules: [],
                    },
                  },
                  adminHeaders
                )
              ).data.promotion

              cart = (
                await api.post(
                  `/store/carts`,
                  {
                    currency_code: "usd",
                    sales_channel_id: salesChannel.id,
                    region_id: region.id,
                    shipping_address: shippingAddressData,
                    items: [
                      { variant_id: product.variants[0].id, quantity: 1 },
                    ],
                  },
                  storeHeadersWithCustomer
                )
              ).data.cart

              const updated = await api.post(
                `/store/carts/${cart.id}`,
                {
                  promo_codes: [percentagePromotion.code],
                },
                storeHeadersWithCustomer
              )

              expect(updated.status).toEqual(200)
              expect(updated.data.cart).toEqual(
                expect.objectContaining({
                  items: expect.arrayContaining([
                    expect.objectContaining({
                      adjustments: [],
                    }),
                  ]),
                })
              )
            })
            it("should apply fixed promotion to lowest priced items first and respect max_quantity across cart", async () => {
              // Create two products with different prices
              const expensiveProduct = (
                await api.post(
                  "/admin/products",
                  {
                    title: "Expensive Product",
                    status: ProductStatus.PUBLISHED,
                    options: [{ title: "Size", values: ["L"] }],
                    variants: [
                      {
                        title: "Large",
                        sku: "expensive-l",
                        options: { Size: "L" },
                        manage_inventory: false,
                        prices: [{ amount: 10000, currency_code: "usd" }], // $100
                      },
                    ],
                    shipping_profile_id: shippingProfile.id,
                  },
                  adminHeaders
                )
              ).data.product

              const cheapProduct = (
                await api.post(
                  "/admin/products",
                  {
                    title: "Cheap Product",
                    status: ProductStatus.PUBLISHED,
                    options: [{ title: "Size", values: ["M"] }],
                    variants: [
                      {
                        title: "Medium",
                        sku: "cheap-m",
                        options: { Size: "M" },
                        manage_inventory: false,
                        prices: [{ amount: 5000, currency_code: "usd" }], // $50
                      },
                    ],
                    shipping_profile_id: shippingProfile.id,
                  },
                  adminHeaders
                )
              ).data.product

              const oncePromotion = (
                await api.post(
                  `/admin/promotions`,
                  {
                    code: "ONCE_PROMO_FIXED",
                    type: PromotionType.STANDARD,
                    status: PromotionStatus.ACTIVE,
                    is_automatic: false,
                    application_method: {
                      type: "fixed",
                      target_type: "items",
                      allocation: "once",
                      value: 1000, // $10 off
                      max_quantity: 2,
                      currency_code: "usd",
                      target_rules: [],
                    },
                  },
                  adminHeaders
                )
              ).data.promotion

              cart = (
                await api.post(
                  `/store/carts`,
                  {
                    currency_code: "usd",
                    sales_channel_id: salesChannel.id,
                    region_id: region.id,
                    shipping_address: shippingAddressData,
                    items: [
                      {
                        variant_id: expensiveProduct.variants[0].id,
                        quantity: 3,
                      },
                      { variant_id: cheapProduct.variants[0].id, quantity: 5 },
                    ],
                    promo_codes: [oncePromotion.code],
                  },
                  storeHeadersWithCustomer
                )
              ).data.cart

              // Should apply $10 discount twice to the cheap product only (lowest price)
              const cheapItem = cart.items.find(
                (i) => i.variant_id === cheapProduct.variants[0].id
              )
              const expensiveItem = cart.items.find(
                (i) => i.variant_id === expensiveProduct.variants[0].id
              )

              expect(cheapItem.adjustments).toHaveLength(1)
              expect(cheapItem.adjustments[0].amount).toBe(2000) // 2 * $10
              expect(cheapItem.adjustments[0].code).toBe(oncePromotion.code)

              expect(expensiveItem.adjustments).toHaveLength(0)
            })
            it("should distribute promotion across multiple items when max_quantity exceeds first item quantity", async () => {
              const product1 = (
                await api.post(
                  "/admin/products",
                  {
                    title: "Product 1",
                    status: ProductStatus.PUBLISHED,
                    options: [{ title: "Size", values: ["S"] }],
                    variants: [
                      {
                        title: "Small",
                        sku: "prod1-s",
                        options: { Size: "S" },
                        manage_inventory: false,
                        prices: [{ amount: 5000, currency_code: "usd" }], // $50
                      },
                    ],
                    shipping_profile_id: shippingProfile.id,
                  },
                  adminHeaders
                )
              ).data.product

              const product2 = (
                await api.post(
                  "/admin/products",
                  {
                    title: "Product 2",
                    status: ProductStatus.PUBLISHED,
                    options: [{ title: "Size", values: ["M"] }],
                    variants: [
                      {
                        title: "Medium",
                        sku: "prod2-m",
                        options: { Size: "M" },
                        manage_inventory: false,
                        prices: [{ amount: 6000, currency_code: "usd" }], // $60
                      },
                    ],
                    shipping_profile_id: shippingProfile.id,
                  },
                  adminHeaders
                )
              ).data.product

              const oncePromotion = (
                await api.post(
                  `/admin/promotions`,
                  {
                    code: "ONCE_PROMO_DISTRIBUTE",
                    type: PromotionType.STANDARD,
                    status: PromotionStatus.ACTIVE,
                    is_automatic: false,
                    application_method: {
                      type: "fixed",
                      target_type: "items",
                      allocation: "once",
                      value: 500, // $5 off
                      max_quantity: 4,
                      currency_code: "usd",
                      target_rules: [],
                    },
                  },
                  adminHeaders
                )
              ).data.promotion

              cart = (
                await api.post(
                  `/store/carts`,
                  {
                    currency_code: "usd",
                    sales_channel_id: salesChannel.id,
                    region_id: region.id,
                    shipping_address: shippingAddressData,
                    items: [
                      { variant_id: product1.variants[0].id, quantity: 2 },
                      { variant_id: product2.variants[0].id, quantity: 3 },
                    ],
                    promo_codes: [oncePromotion.code],
                  },
                  storeHeadersWithCustomer
                )
              ).data.cart

              // Should apply: 2 units to product1 ($50), 2 units to product2 ($60)
              const item1 = cart.items.find(
                (i) => i.variant_id === product1.variants[0].id
              )
              const item2 = cart.items.find(
                (i) => i.variant_id === product2.variants[0].id
              )

              expect(item1.adjustments).toHaveLength(1)
              expect(item1.adjustments[0].amount).toBe(1000) // 2 * $5

              expect(item2.adjustments).toHaveLength(1)
              expect(item2.adjustments[0].amount).toBe(1000) // 2 * $5
            })
            it("should apply percentage promotion with once allocation to lowest priced items", async () => {
              const product1 = (
                await api.post(
                  "/admin/products",
                  {
                    title: "Expensive Product",
                    status: ProductStatus.PUBLISHED,
                    options: [{ title: "Size", values: ["L"] }],
                    variants: [
                      {
                        title: "Large",
                        sku: "expensive-prod",
                        options: { Size: "L" },
                        manage_inventory: false,
                        prices: [{ amount: 10000, currency_code: "usd" }], // $100
                      },
                    ],
                    shipping_profile_id: shippingProfile.id,
                  },
                  adminHeaders
                )
              ).data.product

              const product2 = (
                await api.post(
                  "/admin/products",
                  {
                    title: "Cheap Product",
                    status: ProductStatus.PUBLISHED,
                    options: [{ title: "Size", values: ["S"] }],
                    variants: [
                      {
                        title: "Small",
                        sku: "cheap-prod",
                        options: { Size: "S" },
                        manage_inventory: false,
                        prices: [{ amount: 5000, currency_code: "usd" }], // $50
                      },
                    ],
                    shipping_profile_id: shippingProfile.id,
                  },
                  adminHeaders
                )
              ).data.product

              const oncePromotion = (
                await api.post(
                  `/admin/promotions`,
                  {
                    code: "ONCE_PROMO_PERCENTAGE",
                    type: PromotionType.STANDARD,
                    status: PromotionStatus.ACTIVE,
                    is_automatic: false,
                    application_method: {
                      type: "percentage",
                      target_type: "items",
                      allocation: "once",
                      value: 20, // 20% off
                      max_quantity: 3,
                      currency_code: "usd",
                      target_rules: [],
                    },
                  },
                  adminHeaders
                )
              ).data.promotion

              cart = (
                await api.post(
                  `/store/carts`,
                  {
                    currency_code: "usd",
                    sales_channel_id: salesChannel.id,
                    region_id: region.id,
                    shipping_address: shippingAddressData,
                    items: [
                      { variant_id: product1.variants[0].id, quantity: 5 },
                      { variant_id: product2.variants[0].id, quantity: 4 },
                    ],
                    promo_codes: [oncePromotion.code],
                  },
                  storeHeadersWithCustomer
                )
              ).data.cart

              // Should apply 20% to 3 units of the cheap product
              // Tax-inclusive calculation: (($50 * 1.05) * 3 * 20%) / 1.05 ≈ $28.57 per unit * 3 = ~$2857
              // The promotion inherits tax_inclusive from the cart's currency settings
              const cheapItem = cart.items.find(
                (i) => i.variant_id === product2.variants[0].id
              )
              const expensiveItem = cart.items.find(
                (i) => i.variant_id === product1.variants[0].id
              )

              expect(cheapItem.adjustments).toHaveLength(1)
              // Tax-inclusive: 20% of (3 units * $50 tax-inclusive) accounting for 5% tax
              expect(cheapItem.adjustments[0].amount).toBeCloseTo(2857.14, 0)
              expect(cheapItem.adjustments[0].code).toBe(oncePromotion.code)

              expect(expensiveItem.adjustments).toHaveLength(0)
            })
          it("should only apply promotion on discountable items", async () => {
            const notDiscountableProduct = (
              await api.post(
                "/admin/products",
                {
                  title: "Medusa T-Shirt not discountable",
                  status: ProductStatus.PUBLISHED,
                  handle: "t-shirt-not-discountable",
                  discountable: false,
                  options: [
                    {
                      title: "Size",
                      values: ["S"],
                    },
                  ],
                  variants: [
                    {
                      title: "S",
                      sku: "s-shirt",
                      options: {
                        Size: "S",
                      },
                      manage_inventory: false,
                      prices: [
                        {
                          amount: 1000,
                          currency_code: "usd",
                        },
                      ],
                    },
                  ],

                  shipping_profile_id: shippingProfile.id,
                },
                adminHeaders
              )
            ).data.product

            const cartData = {
              currency_code: "usd",
              sales_channel_id: salesChannel.id,
              region_id: region.id,
              shipping_address: shippingAddressData,
              items: [
                { variant_id: product.variants[0].id, quantity: 1 },
                {
                  variant_id: notDiscountableProduct.variants[0].id,
                  quantity: 1,
                },
              ],
              promo_codes: [promotion.code],
            }

            const cart = (
              await api.post(
                `/store/carts?fields=+items.is_discountable,+items.total,+items.discount_total`,
                cartData,
                storeHeaders
              )
            ).data.cart

            expect(cart).toEqual(
              expect.objectContaining({
                discount_subtotal: 100,
                items: expect.arrayContaining([
                  expect.objectContaining({
                    variant_id: product.variants[0].id,
                    is_discountable: true,
                    unit_price: 1500,
                    total: 1395,
                    discount_total: 105,
                    adjustments: [
                      expect.objectContaining({
                        promotion_id: promotion.id,
                        amount: 100,
                      }),
                    ],
                  }),
                  expect.objectContaining({
                    variant_id: notDiscountableProduct.variants[0].id,
                    is_discountable: false,
                    total: 1000,
                    unit_price: 1000,
                    discount_total: 0,
                    adjustments: [],
                  }),
                ]),
              })
            )
          })
          it("should add a 100 USD tax exclusive promotion for a 105 USD tax inclusive item and logically result in a 0 total with tax 5%", async () => {
            const taxExclPromotion = (
              await api.post(
                `/admin/promotions`,
                {
                  code: "PROMOTION_TAX_EXCLUSIVE",
                  type: PromotionType.STANDARD,
                  status: PromotionStatus.ACTIVE,
                  is_tax_inclusive: false, // Here we apply a tax exclusive promotion to a tax inclusive item in a way that the total SHOULD be 0
                  application_method: {
                    type: "fixed",
                    target_type: "items",
                    allocation: "across",
                    currency_code: "usd",
                    value: 100,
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
              { promo_codes: [taxExclPromotion.code] },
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
                        code: taxExclPromotion.code,
                        amount: 100,
                      }),
                    ]),
                  }),
                ]),
                promotions: expect.arrayContaining([
                  expect.objectContaining({
                    code: "PROMOTION_TAX_EXCLUSIVE",
                    application_method: expect.objectContaining({
                      value: 100,
                    }),
                  }),
                ]),
              })
            )
          })
}
