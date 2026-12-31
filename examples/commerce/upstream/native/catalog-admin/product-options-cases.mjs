// Native Admin product-option CRUD, pinned verbatim from
// integration-tests/http/__tests__/product-option/product-option.spec.ts at 099ee0fc6e36300f7b5d654fbfd157ab573014e9.
// Only the five Admin describes are kept; the GET /store/product-options suites are Store
// behavior and stay out of this slice. Bodies read option ids from the runner fixture.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,option1,option2}) {
      it("should return a list of product options", async () => {
        const res = await api.get("/admin/product-options", adminHeaders)

        expect(res.status).toEqual(200)
        expect(res.data.product_options).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              title: "option1",
              is_exclusive: false,
              values: expect.arrayContaining([
                expect.objectContaining({ value: "A" }),
                expect.objectContaining({ value: "B" }),
                expect.objectContaining({ value: "C" }),
              ]),
            }),
            expect.objectContaining({
              title: "option2",
              is_exclusive: true,
              values: expect.arrayContaining([
                expect.objectContaining({ value: "D" }),
                expect.objectContaining({ value: "E" }),
              ]),
            }),
          ])
        )
      })
      it("should return a list of product options matching free text search param", async () => {
        const res = await api.get("/admin/product-options?q=1", adminHeaders)

        expect(res.status).toEqual(200)
        expect(res.data.product_options.length).toEqual(1)
        expect(res.data.product_options).toEqual(
          expect.arrayContaining([
            expect.objectContaining({ title: "option1" }),
          ])
        )
      })
      it("should return a list of exclusive product options", async () => {
        const res = await api.get(
          "/admin/product-options?is_exclusive=false",
          adminHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.product_options.length).toEqual(1)
        expect(res.data.product_options).toEqual(
          expect.arrayContaining([
            expect.objectContaining({ title: "option1" }),
          ])
        )
      })
      it("should create a product option with value ranks", async () => {
        const option = (
          await api.post(
            `/admin/product-options`,
            {
              title: "option3",
              values: ["D", "E"],
              ranks: {
                E: 1,
                D: 2,
              },
            },
            adminHeaders
          )
        ).data.product_option

        expect(option).toEqual(
          expect.objectContaining({
            title: "option3",
            is_exclusive: false,
            values: expect.arrayContaining([
              expect.objectContaining({
                value: "D",
                rank: 2,
              }),
              expect.objectContaining({
                value: "E",
                rank: 1,
              }),
            ]),
          })
        )
      })
      it("should throw if a rank is specified for invalid value", async () => {
        const error = await api
          .post(
            `/admin/product-options`,
            {
              title: "option3",
              values: ["D", "E"],
              ranks: {
                E: 1,
                invalid: 2,
              },
            },
            adminHeaders
          )
          .catch((err) => err)

        expect(error.response.status).toEqual(400)
        expect(error.response.data.message).toEqual(
          'Value "invalid" is assigned a rank but is not defined in the list of values.'
        )
      })
      it("should fail to create a second global option with an existing title", async () => {
        // option1 is a global (non-exclusive) option titled "option1". Global
        // option titles are unique (partial unique index on product_option),
        // so a second global with the same title is rejected.
        const error = await api
          .post(
            `/admin/product-options`,
            {
              title: "option1",
              values: ["X"],
              is_exclusive: false,
            },
            adminHeaders
          )
          .catch((err) => err)

        expect(error.response.status).toEqual(400)
        expect(error.response.data.message).toContain("already exists")
      })
      it("should allow an exclusive option to reuse a global option's title", async () => {
        // The uniqueness constraint only applies to global options. Exclusive
        // options are scoped to a single product and may repeat titles.
        const option = (
          await api.post(
            `/admin/product-options`,
            {
              title: "option1",
              values: ["X"],
              is_exclusive: true,
            },
            adminHeaders
          )
        ).data.product_option

        expect(option).toEqual(
          expect.objectContaining({
            title: "option1",
            is_exclusive: true,
          })
        )
      })
      it("should return a product option", async () => {
        const res = await api.get(
          `/admin/product-options/${option1.id}`,
          adminHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.product_option.values.length).toEqual(3)
        expect(res.data.product_option).toEqual(
          expect.objectContaining({
            title: "option1",
            is_exclusive: false,
            values: expect.arrayContaining([
              expect.objectContaining({ value: "A" }),
              expect.objectContaining({ value: "B" }),
              expect.objectContaining({ value: "C" }),
            ]),
          })
        )
      })
      it("should update a product option", async () => {
        const option = (
          await api.post(
            `/admin/product-options/${option2.id}`,
            {
              is_exclusive: false,
            },
            adminHeaders
          )
        ).data.product_option

        expect(option.values.length).toEqual(2)
        expect(option).toEqual(
          expect.objectContaining({
            title: "option2",
            is_exclusive: false,
            values: expect.arrayContaining([
              expect.objectContaining({ value: "D" }),
              expect.objectContaining({ value: "E" }),
            ]),
          })
        )

        const res = await api.get(
          "/admin/product-options?is_exclusive=true",
          adminHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.product_options.length).toEqual(0)
      })
      it("should fail to update a product option from global to exclusive", async () => {
        const error = await api
          .post(
            `/admin/product-options/${option1.id}`,
            {
              is_exclusive: true,
            },
            adminHeaders
          )
          .catch((err) => err)

        expect(error.response.status).toEqual(400)
        expect(error.response.data.message).toEqual(
          `Cannot change product option: ${option1.id} from global to exclusive.`
        )
      })
      it("should update a product value ranks", async () => {
        const option = (
          await api.post(
            `/admin/product-options/${option2.id}`,
            {
              ranks: {
                D: 2,
                E: 1,
              },
            },
            adminHeaders
          )
        ).data.product_option

        expect(option.values.length).toEqual(2)
        expect(option).toEqual(
          expect.objectContaining({
            title: "option2",
            is_exclusive: true,
            values: expect.arrayContaining([
              expect.objectContaining({
                value: "D",
                rank: 2,
              }),
              expect.objectContaining({
                value: "E",
                rank: 1,
              }),
            ]),
          })
        )
      })
      it("should throw when trying to update an option that does not exist", async () => {
        const error = await api
          .post(
            `/admin/product-options/iDontExist`,
            {
              is_exclusive: false,
            },
            adminHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(404)
        expect(error.response.data).toEqual({
          message: 'Product option with id "iDontExist" not found',
          type: "not_found",
        })
      })
      it("should delete a product option", async () => {
        await api.delete(`/admin/product-options/${option2.id}`, adminHeaders)

        const res = await api.get("/admin/product-options", adminHeaders)

        expect(res.status).toEqual(200)
        expect(res.data.product_options.length).toEqual(1)
      })
}
