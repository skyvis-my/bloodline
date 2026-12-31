// Native Admin variant batch create/update/delete, pinned verbatim from
// integration-tests/http/__tests__/product/admin/product.spec.ts at 099ee0fc6e36300f7b5d654fbfd157ab573014e9.
// The two rows are the variant-level cases of describe("batch methods"); the product-level and
// collection-level batch rows in the same describe belong to the product-batch slice. Each body
// mints its own two-variant product with its price rows through POST /admin/products and reads the
// result back from the product detail, so the runner supplies only the client, the admin identity,
// the upstream product fixture and the shipping profile it pins into that fixture.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,getProductFixture,shippingProfile}) {
        it("successfully creates, updates, and deletes product variants", async () => {
          const productWithMultipleVariants = getProductFixture({
            title: "Test batch variants",
            handle: "test-batch-variants",
            shipping_profile_id: shippingProfile.id,
            variants: [
              {
                title: "Variant 1",
                prices: [
                  {
                    currency_code: "usd",
                    amount: 100,
                  },
                ],
              },
              {
                title: "Variant 2",
                prices: [
                  {
                    currency_code: "usd",
                    amount: 200,
                  },
                ],
              },
            ],
          })

          const createdProduct = (
            await api.post(
              "/admin/products",
              productWithMultipleVariants,
              adminHeaders
            )
          ).data.product

          const createPayload = {
            title: "Test batch create variant",
            prices: [
              {
                currency_code: "usd",
                amount: 20,
              },
              {
                currency_code: "dkk",
                amount: 10,
              },
            ],
          }

          const updatePayload = {
            id: createdProduct.variants[0].id,
            title: "Test batch update variant",
          }

          const response = await api.post(
            `/admin/products/${createdProduct.id}/variants/batch`,
            {
              create: [createPayload],
              update: [updatePayload],
              delete: [createdProduct.variants[1].id],
            },
            adminHeaders
          )

          const dbData = (
            await api.get(`/admin/products/${createdProduct.id}`, adminHeaders)
          ).data.product.variants

          expect(response.status).toEqual(200)
          expect(dbData).toHaveLength(2)
          expect(dbData).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                title: "Test batch create variant",
              }),
              expect.objectContaining({
                title: "Test batch update variant",
              }),
            ])
          )
        })
        it("should preserve variant prices when batch updating variants", async () => {
          const productWithMultipleVariants = getProductFixture({
            title: "Test batch variants",
            handle: "test-batch-variants",
            shipping_profile_id: shippingProfile.id,
            variants: [
              {
                title: "Variant 1",
                prices: [
                  {
                    currency_code: "usd",
                    amount: 100,
                  },
                ],
              },
              {
                title: "Variant 2",
                prices: [
                  {
                    currency_code: "usd",
                    amount: 200,
                  },
                ],
              },
            ],
          })

          const createdProduct = (
            await api.post(
              "/admin/products",
              productWithMultipleVariants,
              adminHeaders
            )
          ).data.product

          const variant1Id = createdProduct.variants.find(
            (v) => v.title === "Variant 1"
          ).id

          const variant2Id = createdProduct.variants.find(
            (v) => v.title === "Variant 2"
          ).id

          const updatePayload1 = {
            id: variant1Id,
            title: "Test batch update variant",
          }

          const updatePayload2 = {
            id: variant2Id,
            prices: [{ currency_code: "usd", amount: 300 }],
          }

          const response = await api.post(
            `/admin/products/${createdProduct.id}/variants/batch`,
            {
              update: [updatePayload1, updatePayload2],
            },
            adminHeaders
          )

          const dbData = (
            await api.get(
              `/admin/products/${createdProduct.id}?fields=*variants.prices`,
              adminHeaders
            )
          ).data.product.variants

          expect(response.status).toEqual(200)
          expect(dbData).toHaveLength(2)
          expect(dbData).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: variant1Id,
                title: "Test batch update variant",
                prices: expect.arrayContaining([
                  // updated title but price remains the same
                  expect.objectContaining({
                    currency_code: "usd",
                    amount: 100,
                  }),
                ]),
              }),
              expect.objectContaining({
                id: variant2Id,
                prices: expect.arrayContaining([
                  expect.objectContaining({
                    // updated price
                    currency_code: "usd",
                    amount: 300,
                  }),
                ]),
              }),
            ])
          )
        })
}
