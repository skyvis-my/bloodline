// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 226-262
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 337-429
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 431-579
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 606-642
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 914-955
// Verbatim: node examples/commerce/upstream/native/cart-store/source-check.mjs proves this file
// equals git show 099ee0fc:<path> for every pinned range. Assertions are never edited here;
// only the values handed to cases({...}) come from the native host.
import {it} from "node:test"
import {expect} from "expect"
const ProductStatus = {DRAFT:"draft", PUBLISHED:"published"}

export function cases({api,adminHeaders,storeHeaders,storeHeadersWithCustomer,region,salesChannel,product,cart,promotion,shippingAddressData,ProductStatus}) {
        it("should successfully create a cart", async () => {
          const response = await api.post(
            `/store/carts`,
            {
              currency_code: "usd",
              sales_channel_id: salesChannel.id,
              region_id: region.id,
              shipping_address: shippingAddressData,
              items: [{ variant_id: product.variants[0].id, quantity: 1 }],
            },
            storeHeadersWithCustomer
          )

          expect(response.status).toEqual(200)
          expect(response.data.cart).toEqual(
            expect.objectContaining({
              currency_code: "usd",
              items: expect.arrayContaining([
                expect.objectContaining({
                  unit_price: 1500,
                  compare_at_unit_price: null,
                  is_tax_inclusive: true,
                  quantity: 1,
                  tax_lines: [
                    expect.objectContaining({
                      description: "CA Default Rate",
                      code: "CADEFAULT",
                      rate: 5,
                      provider_id: "system",
                    }),
                  ],
                  adjustments: [],
                }),
              ]),
            })
          )
        })
        it("should successfully create a cart with a line item with quantity and calculate prices based on the correct quantity", async () => {
          const productData = {
            title: "Medusa T-Shirt based quantity",
            handle: "t-shirt-with-quantity-prices",
            status: ProductStatus.PUBLISHED,
            options: [
              {
                title: "Size",
                values: ["S"],
              },
            ],
            variants: [
              {
                title: "S",
                sku: "SHIRT-S-BLACK-w-quantity-prices",
                options: {
                  Size: "S",
                },
                manage_inventory: false,
                prices: [
                  {
                    amount: 1500,
                    currency_code: "usd",
                    min_quantity: 1,
                    max_quantity: 4,
                  },
                  {
                    amount: 1000,
                    currency_code: "usd",
                    min_quantity: 5,
                    max_quantity: 10,
                  },
                ],
              },
            ],
          }

          const newProduct = await api.post(
            `/admin/products`,
            productData,
            adminHeaders
          )

          const variantId = newProduct.data.product.variants[0].id

          const newCart = (
            await api.post(
              `/store/carts`,
              {
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                shipping_address: shippingAddressData,
                items: [{ variant_id: variantId, quantity: 6 }],
              },
              storeHeaders
            )
          ).data.cart

          expect(newCart).toEqual(
            expect.objectContaining({
              item_subtotal: 5714.285714285715,
              item_tax_total: 285.7142857142857,
              item_total: 6000,
              items: [
                expect.objectContaining({
                  quantity: 6,
                  title: "Medusa T-Shirt based quantity",
                  unit_price: 1000,
                  updated_at: expect.any(String),
                  variant_barcode: null,
                  variant_id: expect.any(String),
                  variant_sku: "SHIRT-S-BLACK-w-quantity-prices",
                  variant_title: "S",
                }),
              ],
              original_item_subtotal: 5714.285714285715,
              original_item_tax_total: 285.7142857142857,
              original_item_total: 6000,
              original_shipping_subtotal: 0,
              original_shipping_tax_total: 0,
              original_shipping_total: 0,
              original_tax_total: 285.7142857142857,
              original_total: 6000,
              shipping_subtotal: 0,
              shipping_tax_total: 0,
              shipping_total: 0,
              subtotal: 5714.285714285715,
              tax_total: 285.7142857142857,
              total: 6000,
            })
          )
        })
        it("should successfully create a cart with a line items for the same variant with different quantities and calculate prices based on the correct quantity", async () => {
          const productData = {
            title: "Medusa T-Shirt based quantity",
            handle: "t-shirt-with-quantity-prices",
            status: ProductStatus.PUBLISHED,
            options: [
              {
                title: "Size",
                values: ["S"],
              },
            ],
            variants: [
              {
                title: "S",
                sku: "SHIRT-S-BLACK-w-quantity-prices",
                options: {
                  Size: "S",
                },
                manage_inventory: false,
                prices: [
                  {
                    amount: 1500,
                    currency_code: "usd",
                    min_quantity: 1,
                    max_quantity: 4,
                  },
                  {
                    amount: 1000,
                    currency_code: "usd",
                    min_quantity: 5,
                    max_quantity: 10,
                  },
                ],
              },
            ],
          }

          const newProduct = await api.post(
            `/admin/products`,
            productData,
            adminHeaders
          )

          const variantId = newProduct.data.product.variants[0].id

          const newCart = (
            await api.post(
              `/store/carts`,
              {
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                shipping_address: shippingAddressData,
                items: [{ variant_id: variantId, quantity: 6 }],
              },
              storeHeaders
            )
          ).data.cart

          expect(newCart).toEqual(
            expect.objectContaining({
              item_subtotal: 5714.285714285715,
              item_tax_total: 285.7142857142857,
              item_total: 6000,
              items: [
                expect.objectContaining({
                  quantity: 6,
                  title: "Medusa T-Shirt based quantity",
                  unit_price: 1000,
                  updated_at: expect.any(String),
                  variant_barcode: null,
                  variant_id: expect.any(String),
                  variant_sku: "SHIRT-S-BLACK-w-quantity-prices",
                  variant_title: "S",
                }),
              ],
              original_item_subtotal: 5714.285714285715,
              original_item_tax_total: 285.7142857142857,
              original_item_total: 6000,
              original_shipping_subtotal: 0,
              original_shipping_tax_total: 0,
              original_shipping_total: 0,
              original_tax_total: 285.7142857142857,
              original_total: 6000,
              shipping_subtotal: 0,
              shipping_tax_total: 0,
              shipping_total: 0,
              subtotal: 5714.285714285715,
              tax_total: 285.7142857142857,
              total: 6000,
            })
          )

          const updatedCart = (
            await api.post(
              `/store/carts/${newCart.id}/line-items`,
              {
                variant_id: variantId,
                quantity: 1,
                metadata: { custom: true },
              },
              storeHeaders
            )
          ).data.cart

          expect(updatedCart).toEqual(
            expect.objectContaining({
              item_subtotal: 7142.857142857143,
              item_tax_total: 357.14285714285717,
              item_total: 7500,
              items: expect.arrayContaining([
                expect.objectContaining({
                  quantity: 6,
                  title: "Medusa T-Shirt based quantity",
                  unit_price: 1000,
                  updated_at: expect.any(String),
                  variant_barcode: null,
                  variant_id: expect.any(String),
                  variant_sku: "SHIRT-S-BLACK-w-quantity-prices",
                  variant_title: "S",
                }),
                expect.objectContaining({
                  quantity: 1,
                  title: "Medusa T-Shirt based quantity",
                  unit_price: 1500,
                  updated_at: expect.any(String),
                  variant_barcode: null,
                  variant_id: expect.any(String),
                  variant_sku: "SHIRT-S-BLACK-w-quantity-prices",
                  variant_title: "S",
                }),
              ]),
              original_item_subtotal: 7142.857142857143,
              original_item_tax_total: 357.14285714285717,
              original_item_total: 7500,
              original_shipping_subtotal: 0,
              original_shipping_tax_total: 0,
              original_shipping_total: 0,
              original_tax_total: 357.14285714285717,
              original_total: 7500,
              shipping_subtotal: 0,
              shipping_tax_total: 0,
              shipping_total: 0,
              subtotal: 7142.857142857143,
              tax_total: 357.14285714285717,
              total: 7500,
            })
          )
        })
          it("should successfully create cart with price from price list", async () => {
            const response = await api.post(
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

            expect(response.status).toEqual(200)
            expect(response.data.cart).toEqual(
              expect.objectContaining({
                currency_code: "usd",
                items: expect.arrayContaining([
                  expect.objectContaining({
                    unit_price: 350,
                    compare_at_unit_price: 1500,
                    is_tax_inclusive: true,
                    quantity: 1,
                    tax_lines: [
                      expect.objectContaining({
                        description: "CA Default Rate",
                        code: "CADEFAULT",
                        rate: 5,
                        provider_id: "system",
                      }),
                    ],
                    adjustments: [],
                  }),
                ]),
              })
            )
          })
        it("should add item to cart", async () => {
          const response = await api.post(
            `/store/carts/${cart.id}/line-items`,
            {
              variant_id: product.variants[0].id,
              quantity: 1,
            },
            storeHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              currency_code: "usd",
              items: expect.arrayContaining([
                expect.objectContaining({
                  unit_price: 1500,
                  compare_at_unit_price: null,
                  is_tax_inclusive: true,
                  quantity: 2,
                  tax_lines: expect.arrayContaining([
                    expect.objectContaining({
                      description: "CA Default Rate",
                      code: "CADEFAULT",
                      rate: 5,
                      provider_id: "system",
                    }),
                  ]),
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
        })
}
