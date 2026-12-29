import {it} from "node:test"
import {expect} from "expect"
export function cases({api,storeHeaders,adminHeaders,tag1,tag2,wholesaleChannel,seed,createTypedProduct}) {
      const titlesOf = (types, value) =>
        (types.find((type) => type.value === value)?.products ?? [])
          .map((product) => product.title)
          .sort()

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
