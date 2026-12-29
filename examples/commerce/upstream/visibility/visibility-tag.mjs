import {it} from "node:test"
import {expect} from "expect"
export function cases({api,storeHeaders,adminHeaders,tag1,tag2,wholesaleChannel,seed,createTaggedProduct}) {
      const titlesOf = (tags, value) =>
        (tags.find((tag) => tag.value === value)?.products ?? [])
          .map((product) => product.title)
          .sort()

      it("does not expand unpublished products", async () => {
        await seed()

        const res = await api.get("/store/product-tags", storeHeaders)

        expect(res.status).toEqual(200)
        expect(titlesOf(res.data.product_tags, "test1")).toEqual([
          "published product",
        ])
      })
      it("does not expand unpublished products for explicitly requested fields", async () => {
        await seed()

        const res = await api.get(
          "/store/product-tags?fields=id,value,products.id,products.title",
          storeHeaders
        )

        expect(titlesOf(res.data.product_tags, "test1")).toEqual([
          "published product",
        ])
      })
      it("returns a tag whose products are all unpublished", async () => {
        await createTaggedProduct("draft product", "draft", tag2.id)

        const res = await api.get("/store/product-tags", storeHeaders)

        const tag = res.data.product_tags.find((t) => t.value === "test2")
        expect(tag).toBeDefined()
        expect(tag.products).toEqual([])
      })
      it("does not expose the variants of unpublished products", async () => {
        await seed()

        const res = await api.get(
          "/store/product-tags?fields=id,value,products.title,products.variants.sku",
          storeHeaders
        )

        expect(JSON.stringify(res.data)).not.toContain("draft product-sku")
        expect(JSON.stringify(res.data)).toContain("published product-sku")
        expect(JSON.stringify(res.data)).not.toContain("wholesale product-sku")
      })
      it("does not expand products outside the publishable key's sales channels", async () => {
        await api.post(
          "/admin/products",
          {
            title: "wholesale product",
            status: "published",
            tags: [{ id: tag1.id }],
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
          `/store/product-tags/${tag1.id}?fields=*products`,
          storeHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.product_tag.products).toEqual([])
      })
      it("does not expand unpublished products", async () => {
        await api.post(
          "/admin/products",
          {
            title: "draft product",
            status: "draft",
            tags: [{ id: tag1.id }],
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
          `/store/product-tags/${tag1.id}?fields=id,products.title`,
          storeHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.product_tag.products).toEqual([])
      })
}
