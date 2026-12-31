// Native Admin variant option batch, pinned verbatim from
// integration-tests/http/__tests__/product/admin/product.spec.ts at 099ee0fc6e36300f7b5d654fbfd157ab573014e9.
// Only the nine cases under the nested POST /admin/products/:id/options/batch describe are
// kept; the soft-deletion cases after them and the batch variant/product slices belong elsewhere.
// The describe's beforeEach (Color and Size options) is not a case body, so the runner seeds
// colorOption and sizeOption over Admin HTTP, and baseProduct is the standard size/color fixture.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,baseProduct,colorOption,sizeOption}) {
        it("should link existing options to product", async () => {
          const payload = {
            add: [colorOption.id, sizeOption.id],
          }

          const response = await api.post(
            `/admin/products/${baseProduct.id}/options/batch`,
            payload,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.product.options.length).toEqual(4) // 2 new ones and 2 it already had
          expect(response.data.product.options).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: baseProduct.options[0].id,
              }),
              expect.objectContaining({
                id: baseProduct.options[1].id,
              }),
              expect.objectContaining({
                id: colorOption.id,
              }),
              expect.objectContaining({
                id: sizeOption.id,
              }),
            ])
          )
        })
        it("should unlink existing options from product", async () => {
          let response = await api.post(
            `/admin/products/${baseProduct.id}/options/batch`,
            {
              add: [colorOption.id, sizeOption.id],
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.product.options.length).toEqual(4) // 2 new ones and 2 it already had

          const payload = {
            remove: [colorOption.id, sizeOption.id],
          }

          response = await api.post(
            `/admin/products/${baseProduct.id}/options/batch`,
            payload,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.product.options.length).toEqual(2)
        })
        it("should link a new options to product", async () => {
          const payload = {
            add: [
              colorOption.id,
              sizeOption.id,
              { title: "new", values: ["A", "B"] },
            ],
          }

          const response = await api.post(
            `/admin/products/${baseProduct.id}/options/batch`,
            payload,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.product.options.length).toEqual(5) // 3 new ones and 2 it already had
          expect(response.data.product.options).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: colorOption.id,
              }),
              expect.objectContaining({
                id: sizeOption.id,
              }),
              expect.objectContaining({
                title: "new",
              }),
              expect.objectContaining({
                id: baseProduct.options[0].id,
              }),
              expect.objectContaining({
                id: baseProduct.options[1].id,
              }),
            ])
          )
        })
        it("should return the product's options in the order they were created and append linked options", async () => {
          expect(baseProduct.options.map((option) => option.title)).toEqual([
            "size",
            "color",
          ])
          expect(
            baseProduct.options[0].values.map((value) => value.value)
          ).toEqual(["large", "small"])

          const response = await api.post(
            `/admin/products/${baseProduct.id}/options/batch`,
            { add: [colorOption.id, { title: "new", values: ["A", "B"] }] },
            adminHeaders
          )

          expect(
            response.data.product.options.map((option) => option.title)
          ).toEqual(["size", "color", "Color", "new"])
        })
        it("should reorder the product's options", async () => {
          const [baseSize, baseColor] = baseProduct.options

          const response = await api.post(
            `/admin/products/${baseProduct.id}/options/batch`,
            {
              add: [sizeOption.id, { title: "Material", values: ["Cotton"] }],
              ranks: { Size: 0, color: 1, Material: 2, size: 3 },
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(
            response.data.product.options.map((option) => option.title)
          ).toEqual(["Size", "color", "Material", "size"])

          const product = (
            await api.get(
              `/admin/products/${baseProduct.id}?fields=options.id,variants.options.option_id`,
              adminHeaders
            )
          ).data.product

          expect(product.options.map((option) => option.id)).toEqual([
            sizeOption.id,
            baseColor.id,
            expect.any(String),
            baseSize.id,
          ])
          expect(
            product.variants[0].options.map((value) => value.option_id)
          ).toEqual([baseColor.id, baseSize.id])
        })
        it("should order the product's options as their ids are passed on update", async () => {
          const [baseSize, baseColor] = baseProduct.options

          const response = await api.post(
            `/admin/products/${baseProduct.id}`,
            { option_ids: [baseColor.id, baseSize.id] },
            adminHeaders
          )

          expect(
            response.data.product.options.map((option) => option.id)
          ).toEqual([baseColor.id, baseSize.id])
        })
        it("should throw when ranking an option that isn't linked to the product", async () => {
          const error = await api
            .post(
              `/admin/products/${baseProduct.id}/options/batch`,
              { ranks: { Color: 0 } },
              adminHeaders
            )
            .catch((e) => e)

          expect(error.response.status).toEqual(400)
          expect(error.response.data.message).toEqual(
            "Cannot rank product options that aren't linked to the product: [Color]"
          )
        })
        it("should rank the values of an exclusive option", async () => {
          const [baseSize] = baseProduct.options

          const response = await api.post(
            `/admin/products/${baseProduct.id}/options/batch`,
            {
              update: [
                {
                  product_option_id: baseSize.id,
                  add: [{ value: "medium" }],
                  ranks: { small: 0, medium: 1, large: 2 },
                },
              ],
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(
            response.data.product.options
              .find((option) => option.id === baseSize.id)
              .values.map((value) => value.value)
          ).toEqual(["small", "medium", "large"])
        })
        it("should throw when ranking the values of a global option", async () => {
          await api.post(
            `/admin/products/${baseProduct.id}/options/batch`,
            { add: [sizeOption.id] },
            adminHeaders
          )

          const error = await api
            .post(
              `/admin/products/${baseProduct.id}/options/batch`,
              {
                update: [
                  {
                    product_option_id: sizeOption.id,
                    ranks: { M: 0, L: 1 },
                  },
                ],
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(error.response.status).toEqual(400)
          expect(error.response.data.message).toEqual(
            `The values of global product options can only be ranked by updating the option itself: [${sizeOption.id}]`
          )

          const product = (
            await api.get(`/admin/products/${baseProduct.id}`, adminHeaders)
          ).data.product

          expect(
            product.options
              .find((option) => option.id === sizeOption.id)
              .values.map((value) => value.value)
          ).toEqual(["L", "M"])
        })
}
