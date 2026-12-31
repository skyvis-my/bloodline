import {expect} from "expect"

// Upstream product-type/store/product-type.spec.ts (Medusa 2.25.6, 099ee0fc6e): the eight store
// declarations copied byte-exact from the ranges pinned in ranges.json. Upstream reuses the tag spec
// tag1/tag2 names for its product types, so those names stay here and run.test.mjs fills them from
// POST /admin/product-types. The helpers written between the blocks are hoisted below as they are.
export function cases({api,adminHeaders,storeHeaders,tag1,tag2,retailChannel,wholesaleChannel}) {
      const createTypedProduct = async (
        title,
        status,
        typeId,
        channelId = retailChannel.id
      ) =>
        (
          await api.post(
            "/admin/products",
            {
              title,
              status,
              type_id: typeId,
              sales_channels: [{ id: channelId }],
              options: [{ title: "size", values: ["one"] }],
              variants: [
                {
                  title: "one",
                  options: { size: "one" },
                  sku: `${title}-sku`,
                  prices: [{ currency_code: "usd", amount: 10 }],
                },
              ],
            },
            adminHeaders
          )
        ).data.product

      const seed = async () => {
        await createTypedProduct("draft product", "draft", tag1.id)
        await createTypedProduct("published product", "published", tag1.id)
        await createTypedProduct(
          "wholesale product",
          "published",
          tag1.id,
          wholesaleChannel.id
        )
      }

      const titlesOf = (types, value) =>
        (types.find((type) => type.value === value)?.products ?? [])
          .map((product) => product.title)
          .sort()
      it("returns a list of product types", async () => {
        const res = await api.get("/store/product-types", storeHeaders)

        expect(res.status).toEqual(200)
        expect(res.data.product_types).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              value: "test1",
              external_id: "ext-test-01",
            }),
            expect.objectContaining({
              value: "test2",
            }),
          ])
        )
      })
      it("returns a list of product types matching external_id search param", async () => {
        const res = await api.get(
          "/store/product-types?external_id=ext-test-01",
          storeHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.product_types.length).toEqual(1)
        expect(res.data.product_types).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              value: "test1",
              external_id: "ext-test-01",
            }),
          ])
        )
      })
      it("returns a list of product types matching free text search param", async () => {
        const res = await api.get("/store/product-types?q=1", storeHeaders)

        expect(res.status).toEqual(200)
        expect(res.data.product_types.length).toEqual(1)
        expect(res.data.product_types).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              value: "test1",
              external_id: "ext-test-01",
            }),
          ])
        )
      })
      it("does not expand unpublished products", async () => {
        await seed()

        const res = await api.get("/store/product-types", storeHeaders)

        expect(res.status).toEqual(200)
        expect(titlesOf(res.data.product_types, "test1")).toEqual([
          "published product",
        ])
      })
      it("does not expand unpublished products for explicitly requested fields", async () => {
        await seed()

        const res = await api.get(
          "/store/product-types?fields=id,value,products.id,products.title",
          storeHeaders
        )

        expect(titlesOf(res.data.product_types, "test1")).toEqual([
          "published product",
        ])
      })
      it("returns a type whose products are all unpublished", async () => {
        await createTypedProduct("draft product", "draft", tag2.id)

        const res = await api.get("/store/product-types", storeHeaders)

        const type = res.data.product_types.find((t) => t.value === "test2")
        expect(type).toBeDefined()
        expect(type.products).toEqual([])
      })
      it("does not expand products outside the publishable key's sales channels", async () => {
        await api.post(
          "/admin/products",
          {
            title: "wholesale product",
            status: "published",
            type_id: tag1.id,
            sales_channels: [{ id: wholesaleChannel.id }],
            options: [{ title: "size", values: ["one"] }],
            variants: [
              {
                title: "one",
                options: { size: "one" },
                prices: [{ currency_code: "usd", amount: 10 }],
              },
            ],
          },
          adminHeaders
        )

        const res = await api.get(
          `/store/product-types/${tag1.id}?fields=*products`,
          storeHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.product_type.products).toEqual([])
      })
      it("does not expand unpublished products", async () => {
        await api.post(
          "/admin/products",
          {
            title: "draft product",
            status: "draft",
            type_id: tag1.id,
            options: [{ title: "size", values: ["one"] }],
            variants: [
              {
                title: "one",
                options: { size: "one" },
                prices: [{ currency_code: "usd", amount: 10 }],
              },
            ],
          },
          adminHeaders
        )

        const res = await api.get(
          `/store/product-types/${tag1.id}?fields=id,products.title`,
          storeHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.product_type.products).toEqual([])
      })
}
