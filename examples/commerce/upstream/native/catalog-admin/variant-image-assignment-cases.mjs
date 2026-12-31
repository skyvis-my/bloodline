// Native Admin variant-image batch assignment, pinned verbatim from
// integration-tests/http/__tests__/product/admin/product.spec.ts at 099ee0fc6e36300f7b5d654fbfd157ab573014e9.
// The two describes at lines 4549 and 4730 drive the image-to-variants and the variants-to-images
// batch endpoints from opposite ends of the same relation. Each body mints its own published
// product, its variants and its images through Admin HTTP, so the runner seeds no rows and hands
// over only the client and the admin identity.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders}) {
        it("should batch assign and remove variants from images", async () => {
          // Create a product with multiple images
          const productWithMultipleImages = await api.post(
            "/admin/products",
            {
              title: "product with multiple images",
              status: "published",
              options: [
                {
                  title: "size",
                  values: ["large", "small"],
                },
                {
                  title: "color",
                  values: ["red", "blue"],
                },
              ],
              images: [
                {
                  url: "https://via.placeholder.com/100",
                },
                {
                  url: "https://via.placeholder.com/200",
                },
                {
                  url: "https://via.placeholder.com/300",
                },
              ],
            },
            adminHeaders
          )

          const product = productWithMultipleImages.data.product

          const variant1Response = await api.post(
            `/admin/products/${product.id}/variants`,
            {
              title: "variant 1",
              options: { size: "large", color: "red" },
              prices: [{ currency_code: "usd", amount: 100 }],
            },
            adminHeaders
          )

          const variant2Response = await api.post(
            `/admin/products/${product.id}/variants`,
            {
              title: "variant 2",
              options: { size: "small", color: "blue" },
              prices: [{ currency_code: "usd", amount: 200 }],
            },
            adminHeaders
          )

          const variant1 = variant1Response.data.product.variants.find(
            (v) => v.title === "variant 1"
          )
          const variant2 = variant2Response.data.product.variants.find(
            (v) => v.title === "variant 2"
          )

          const addResponse = await api.post(
            `/admin/products/${product.id}/images/${product.images[0].id}/variants/batch`,
            {
              add: [variant1.id, variant2.id],
            },
            adminHeaders
          )

          expect(addResponse.status).toBe(200)
          expect(addResponse.data.added).toHaveLength(2)
          expect(addResponse.data.added).toContain(variant1.id)
          expect(addResponse.data.added).toContain(variant2.id)

          const addResponse2 = await api.post(
            `/admin/products/${product.id}/images/${product.images[1].id}/variants/batch`,
            {
              add: [variant1.id],
            },
            adminHeaders
          )

          expect(addResponse2.status).toBe(200)
          expect(addResponse2.data.added).toHaveLength(1)
          expect(addResponse2.data.added).toContain(variant1.id)

          const variant1WithImages = await api.get(
            `/admin/products/${product.id}/variants/${variant1.id}?fields=*images`,
            adminHeaders
          )

          const variant2WithImages = await api.get(
            `/admin/products/${product.id}/variants/${variant2.id}?fields=*images`,
            adminHeaders
          )

          expect(variant1WithImages.data.variant.images).toHaveLength(3)

          // Variant 1 should have both images (first and second)
          expect(variant1WithImages.data.variant.images).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: product.images[0].id, // Variant image
              }),
              expect.objectContaining({
                id: product.images[1].id, // Variant image
              }),
              expect.objectContaining({
                id: product.images[2].id, // General product image
              }),
            ])
          )

          expect(variant2WithImages.data.variant.images).toHaveLength(2)

          // Variant 2 should have the first image
          expect(variant2WithImages.data.variant.images).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: product.images[0].id, // Variant image
              }),
              expect.objectContaining({
                id: product.images[2].id, // General product image
              }),
            ])
          )

          const removeResponse = await api.post(
            `/admin/products/${product.id}/images/${product.images[0].id}/variants/batch`,
            {
              remove: [variant1.id],
            },
            adminHeaders
          )

          expect(removeResponse.status).toBe(200)
          expect(removeResponse.data.removed).toHaveLength(1)
          expect(removeResponse.data.removed).toContain(variant1.id)

          const variant1WithImagesAfterRemove = await api.get(
            `/admin/products/${product.id}/variants/${variant1.id}?fields=*images`,
            adminHeaders
          )

          expect(
            variant1WithImagesAfterRemove.data.variant.images
          ).toHaveLength(2)
          expect(variant1WithImagesAfterRemove.data.variant.images).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: product.images[1].id, // Variant image
              }),
              expect.objectContaining({
                id: product.images[2].id, // General product image
              }),
            ])
          )

          const variant2WithImagesAfterRemove = await api.get(
            `/admin/products/${product.id}/variants/${variant2.id}?fields=*images`,
            adminHeaders
          )

          expect(
            variant2WithImagesAfterRemove.data.variant.images
          ).toHaveLength(2)
          expect(variant2WithImagesAfterRemove.data.variant.images).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                // Removed from the first variant but still on the second
                id: product.images[0].id,
              }),
              expect.objectContaining({
                id: product.images[2].id,
              }),
            ])
          )
        })
        it("should batch manage images for a specific variant", async () => {
          // Create a product with multiple images and variants
          const productWithMultipleImages = await api.post(
            "/admin/products",
            {
              title: "product for variant image batch management",
              status: "published",
              options: [
                {
                  title: "size",
                  values: ["large", "small"],
                },
                {
                  title: "color",
                  values: ["red", "blue"],
                },
              ],
              images: [
                {
                  url: "https://via.placeholder.com/100",
                },
                {
                  url: "https://via.placeholder.com/200",
                },
                {
                  url: "https://via.placeholder.com/300",
                },
                {
                  url: "https://via.placeholder.com/400",
                },
              ],
              variants: [
                {
                  title: "variant 1",
                  options: { size: "large", color: "red" },
                  prices: [{ currency_code: "usd", amount: 100 }],
                },
                {
                  title: "variant 2",
                  options: { size: "small", color: "blue" },
                  prices: [{ currency_code: "usd", amount: 200 }],
                },
              ],
            },
            adminHeaders
          )

          const product = productWithMultipleImages.data.product
          const variant1 = product.variants.find((v) => v.title === "variant 1")
          const variant2 = product.variants.find((v) => v.title === "variant 2")

          // First, assign some images to variant1
          const initialAssignResponse = await api.post(
            `/admin/products/${product.id}/variants/${variant1.id}/images/batch`,
            {
              add: [product.images[0].id, product.images[1].id],
            },
            adminHeaders
          )

          expect(initialAssignResponse.status).toBe(200)
          expect(initialAssignResponse.data.added).toHaveLength(2)
          expect(initialAssignResponse.data.added).toEqual(
            expect.arrayContaining([product.images[0].id, product.images[1].id])
          )

          // Now batch manage images for variant1: add one more, remove one
          const batchResponse = await api.post(
            `/admin/products/${product.id}/variants/${variant1.id}/images/batch`,
            {
              add: [product.images[2].id],
              remove: [product.images[0].id],
            },
            adminHeaders
          )

          expect(batchResponse.status).toBe(200)
          expect(batchResponse.data.added).toHaveLength(1)
          expect(batchResponse.data.added).toEqual(
            expect.arrayContaining([product.images[2].id])
          )
          expect(batchResponse.data.removed).toHaveLength(1)
          expect(batchResponse.data.removed).toEqual(
            expect.arrayContaining([product.images[0].id])
          )

          // Verify the final state by checking variant1 images
          const variant1WithImages = await api.get(
            `/admin/products/${product.id}/variants/${variant1.id}?fields=*images`,
            adminHeaders
          )

          // Should have 3 images: images[0] and images[3] (general product image), images[1] and images[2] variant scoped
          expect(variant1WithImages.data.variant.images).toHaveLength(4)
          expect(variant1WithImages.data.variant.images).toEqual(
            expect.arrayContaining([
              expect.objectContaining({ id: product.images[0].id }),
              expect.objectContaining({ id: product.images[1].id }),
              expect.objectContaining({ id: product.images[2].id }),
              expect.objectContaining({ id: product.images[3].id }),
            ])
          )

          // Verify variant2
          const variant2WithImages = await api.get(
            `/admin/products/${product.id}/variants/${variant2.id}?fields=*images`,
            adminHeaders
          )

          // Should only have the general product image
          expect(variant2WithImages.data.variant.images).toHaveLength(2)
          expect(variant2WithImages.data.variant.images).toEqual(
            expect.arrayContaining([
              expect.objectContaining({ id: product.images[0].id }),
              expect.objectContaining({ id: product.images[3].id }),
            ])
          )
        })
}
