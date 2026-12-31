// Lane p05_product (admin), pinned verbatim from
// integration-tests/http/__tests__/product/admin/product.spec.ts at
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9. Only the soft-deleted catalog reads, the product
// delete and the two variant-delete shapes under the batch/update describes are kept; the
// describes' own beforeEach/beforeAll bodies are not test bodies and are rebuilt by the runner.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,baseProduct,deletedProduct}) {
        it("returns a list of deleted products with free text query", async () => {
          // BREAKING: Comparison operators changed, so eg. `gt` became `$gt`
          const response = await api
            .get(
              `/admin/products?deleted_at[$gt]=01-26-1990&with_deleted=true&q=test`,
              adminHeaders
            )
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(1)
          expect(response.data.products).toHaveLength(1)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: deletedProduct.id,
              }),
            ])
          )
        })
        it("returns a list of deleted products", async () => {
          const response = await api
            .get(
              `/admin/products?deleted_at[$gt]=01-26-1990&with_deleted=true`,
              adminHeaders
            )
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(1)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: deletedProduct.id,
              }),
            ])
          )
        })
        it("successfully deletes a product", async () => {
          const response = await api
            .delete(`/admin/products/${baseProduct.id}`, adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)

          expect(response.data).toEqual(
            expect.objectContaining({
              id: baseProduct.id,
              deleted: true,
            })
          )
        })
        it("deletes a variant that belongs to the product in the URL", async () => {
          const variant = baseProduct.variants[0]

          const response = await api.delete(
            `/admin/products/${baseProduct.id}/variants/${variant.id}`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data).toEqual(
            expect.objectContaining({
              id: variant.id,
              object: "variant",
              deleted: true,
              parent: expect.objectContaining({ id: baseProduct.id }),
            })
          )
        })
        it("keeps the existing response when the variant does not exist", async () => {
          const response = await api.delete(
            `/admin/products/${baseProduct.id}/variants/variant_does_not_exist`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data).toEqual(
            expect.objectContaining({
              id: "variant_does_not_exist",
              object: "variant",
              deleted: true,
            })
          )
        })
}
