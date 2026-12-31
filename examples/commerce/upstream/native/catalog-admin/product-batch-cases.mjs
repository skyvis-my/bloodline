// Native Admin product batch methods, pinned verbatim from
// integration-tests/http/__tests__/product/admin/product.spec.ts at 099ee0fc6e36300f7b5d654fbfd157ab573014e9.
// Only the four product-level rows of the pinned describe("batch methods") are here; the
// variant rows at 4196-4373 belong to the variant-batch slice. Bodies are byte-verbatim with
// upstream indentation. None of the four spans carries a TypeScript annotation at this commit, so
// the file stays .mjs and loads without type stripping, which matters because the contract runner
// invokes bare node --test.
import {it} from "node:test"
import {expect} from "expect"

// getProductFixture, baseProduct, publishedProduct, baseCollection and shippingProfile are the
// rows the pinned beforeAll snapshot produced, rebuilt over Admin HTTP by
// ../../parity/product/fixture.mjs. The pinned spec sends no idempotency key on these batch
// posts, so the runner passes adminHeaders as the spec's third argument and nothing more.
export function cases({api,adminHeaders,getProductFixture,baseProduct,publishedProduct,baseCollection,shippingProfile}) {
        it("successfully creates, updates, and deletes products", async () => {
          const createPayload = getProductFixture({
            weight: 100,
            length: 200,
            height: 300,
            width: 400,
            title: "Test batch create",
            handle: "test-batch-create",
            shipping_profile_id: shippingProfile.id,
          })

          const updatePayload = {
            weight: 101,
            length: 201,
            height: 301,
            width: 401,
            id: publishedProduct.id,
            title: "Test batch update",
          }

          const response = await api.post(
            "/admin/products/batch",
            {
              create: [createPayload],
              update: [updatePayload],
              delete: [baseProduct.id],
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.created).toHaveLength(1)
          expect(response.data.updated).toHaveLength(1)
          expect(response.data.deleted.ids).toHaveLength(1)

          expect(response.data.created).toEqual([
            expect.objectContaining({
              title: "Test batch create",
            }),
          ])

          expect(response.data.updated).toEqual([
            expect.objectContaining({
              title: "Test batch update",
            }),
          ])

          expect(response.data.deleted).toEqual(
            expect.objectContaining({ ids: [baseProduct.id] })
          )

          const dbData = (await api.get("/admin/products", adminHeaders)).data
            .products

          expect(dbData).toHaveLength(3)
          expect(dbData).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                title: "Test batch create",
              }),
              expect.objectContaining({
                title: "Test batch update",
              }),
            ])
          )
        })
        it("should successfully delete products", async () => {
          const response = await api.post(
            "/admin/products/batch",
            { delete: [baseProduct.id] },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.created).toHaveLength(0)
          expect(response.data.updated).toHaveLength(0)
          expect(response.data.deleted.ids).toHaveLength(1)

          expect(response.data.created).toEqual([])
          expect(response.data.updated).toEqual([])
          expect(response.data.deleted).toEqual(
            expect.objectContaining({ ids: [baseProduct.id] })
          )
        })
        it("successfully adds and removes products to a collection", async () => {
          const response = await api.post(
            `/admin/collections/${baseCollection.id}/products`,
            {
              add: [publishedProduct.id],
              remove: [baseProduct.id],
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.collection).toBeTruthy()

          const collection = (
            await api.get(
              `/admin/collections/${baseCollection.id}?fields=*products`,
              adminHeaders
            )
          ).data.collection

          expect(collection.products).toHaveLength(1)
          expect(collection.products[0]).toEqual(
            expect.objectContaining({
              id: publishedProduct.id,
            })
          )
        })
        it("should successfully handle successive updates on prices", async () => {
          const response = await api.post(
            "/admin/products/batch",
            {
              create: [
                getProductFixture({
                  title: "title1",
                  variants: [
                    {
                      title: "variant1",
                      prices: [{ currency_code: "usd", amount: 100 }],
                    },
                  ],
                }),
                getProductFixture({
                  title: "title2",
                  variants: [
                    {
                      title: "variant2",
                      prices: [{ currency_code: "usd", amount: 200 }],
                    },
                  ],
                }),
                getProductFixture({
                  title: "title3",
                  variants: [
                    {
                      title: "variant3",
                      prices: [{ currency_code: "usd", amount: 300 }],
                    },
                  ],
                }),
              ],
              update: [],
              delete: [baseProduct.id],
            },
            adminHeaders
          )
          const created = response.data.created
          const created1 = created.find((p) => p.title === "title1")
          const created2 = created.find((p) => p.title === "title2")
          const created3 = created.find((p) => p.title === "title3")

          // Update the first and third product price to shuffle their order in the DB
          await api.post(
            `/admin/products/batch`,
            {
              update: [
                {
                  id: created1.id,
                  variants: [
                    {
                      id: created1.variants[0].id,
                      prices: [{ currency_code: "usd", amount: 101 }],
                    },
                  ],
                },
                {
                  id: created3.id,
                  variants: [
                    {
                      id: created3.variants[0].id,
                      prices: [{ currency_code: "usd", amount: 301 }],
                    },
                  ],
                },
              ],
            },
            adminHeaders
          )

          // Update all products now
          await api.post(
            `/admin/products/batch`,
            {
              update: [
                {
                  id: created1.id,
                  variants: [
                    {
                      id: created1.variants[0].id,
                      prices: [{ currency_code: "usd", amount: 102 }],
                    },
                  ],
                },
                {
                  id: created2.id,
                  variants: [
                    {
                      id: created2.variants[0].id,
                      prices: [{ currency_code: "usd", amount: 202 }],
                    },
                  ],
                },
                {
                  id: created3.id,
                  variants: [
                    {
                      id: created3.variants[0].id,
                      prices: [{ currency_code: "usd", amount: 302 }],
                    },
                  ],
                },
              ],
            },
            adminHeaders
          )

          // Get the first product
          const product1 = (
            await api.get(`/admin/products/${created1.id}`, adminHeaders)
          ).data.product
          const product2 = (
            await api.get(`/admin/products/${created2.id}`, adminHeaders)
          ).data.product
          const product3 = (
            await api.get(`/admin/products/${created3.id}`, adminHeaders)
          ).data.product
          expect(product1.variants[0].prices[0].amount).toEqual(102)
          expect(product2.variants[0].prices[0].amount).toEqual(202)
          expect(product3.variants[0].prices[0].amount).toEqual(302)
        })
}
