// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 7472-7607
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 7609-7745
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 8090-8192
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 8194-8292
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 8294-8395
// Verbatim: node examples/commerce/upstream/native/promotions/source-check.mjs proves this file
// equals git show 099ee0fc:<path> for every pinned range. Assertions are never edited here;
// only the values handed to cases({...}) come from the native host.
import {it} from "node:test"
import {expect} from "expect"
const PromotionType = {STANDARD:"standard", BUYGET:"buyget"}
const PromotionStatus = {DRAFT:"draft", ACTIVE:"active", INACTIVE:"inactive"}
const PromotionActions = {ADD:"add", REMOVE:"remove", REPLACE:"replace"}
const PromotionRuleOperator = {GTE:"gte", LTE:"lte", GT:"gt", LT:"lt", EQ:"eq", NE:"ne", IN:"in"}
const ProductStatus = {DRAFT:"draft", PUBLISHED:"published"}
const CampaignBudgetType = {SPEND:"spend", USAGE:"usage", USE_BY_ATTRIBUTE:"use_by_attribute", SPEND_BY_ATTRIBUTE:"spend_by_attribute"}

export function cases({api,
  adminHeaders,
  storeHeaders,
  storeHeadersWithCustomer,
  shippingAddressData,
  region,
  cart,
  salesChannel,
  shippingProfile}) {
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
}
