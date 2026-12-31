import {expect} from "expect"

// Upstream product-tag/store/product-tag.spec.ts (Medusa 2.25.6, 099ee0fc6e): the nine store
// declarations copied byte-exact from the ranges pinned in ranges.json. The product factory, the seed
// round and the title reader sit between the blocks upstream, so they move into this preamble unchanged
// and every pinned body keeps its own spacing. run.test.mjs supplies the beforeAll fixtures and purges
// the rows each case created.
export function cases({api,adminHeaders,storeHeaders,tag1,tag2,retailChannel,wholesaleChannel}) {
      const createTaggedProduct = async (
        title,
        status,
        tagId,
        channelId = retailChannel.id
      ) =>
        (
          await api.post(
            "/admin/products",
            {
              title,
              status,
              tags: [{ id: tagId }],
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
        await createTaggedProduct("draft product", "draft", tag1.id)
        await createTaggedProduct("published product", "published", tag1.id)
        await createTaggedProduct(
          "wholesale product",
          "published",
          tag1.id,
          wholesaleChannel.id
        )
      }

      const titlesOf = (tags, value) =>
        (tags.find((tag) => tag.value === value)?.products ?? [])
          .map((product) => product.title)
          .sort()
      it("returns a list of product tags", async () => {
        const res = await api.get("/store/product-tags", storeHeaders)

        expect(res.status).toEqual(200)
        expect(res.data.product_tags).toEqual(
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
      it("returns a list of product tags matching external_id search param", async () => {
        const res = await api.get(
          "/store/product-tags?external_id=ext-test-01",
          storeHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.product_tags.length).toEqual(1)
        expect(res.data.product_tags).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              value: "test1",
              external_id: "ext-test-01",
            }),
          ])
        )
      })
      it("returns a list of product tags matching free text search param", async () => {
        const res = await api.get("/store/product-tags?q=1", storeHeaders)

        expect(res.status).toEqual(200)
        expect(res.data.product_tags.length).toEqual(1)
        expect(res.data.product_tags).toEqual(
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
