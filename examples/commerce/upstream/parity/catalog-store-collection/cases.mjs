import {expect} from "expect"

// Upstream collection/store/collection.spec.ts (Medusa 2.25.6, 099ee0fc6e): the six store
// declarations copied byte-exact from the ranges pinned in ranges.json. Upstream keeps the product
// factory and the title reader between the blocks, so they are hoisted below exactly as written and the
// pinned bodies stay untouched. run.test.mjs rebuilds the beforeAll fixtures and clears the product
// table where upstream restored a database snapshot.
export function cases({api,adminHeaders,storeHeaders,baseCollection,baseCollection1,baseCollection2,
  retailChannel,wholesaleChannel}) {
      const seed = async (collectionId) => {
        const create = async (title, status, channelId = retailChannel.id) =>
          (
            await api.post(
              "/admin/products",
              {
                title,
                status,
                sales_channels: [{ id: channelId }],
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
          ).data.product

        const draft = await create("draft product", "draft")
        const published = await create("published product", "published")
        const otherChannel = await create(
          "wholesale product",
          "published",
          wholesaleChannel.id
        )

        await api.post(
          `/admin/collections/${collectionId}/products`,
          { add: [draft.id, published.id, otherChannel.id] },
          adminHeaders
        )
      }

      const titlesOf = (collection) =>
        (collection?.products ?? []).map((product) => product.title).sort()
        it("gets collection", async () => {
          const response = await api.get(
            `/store/collections/${baseCollection.id}`,
            storeHeaders
          )

          expect(response.data.collection).toEqual(
            expect.objectContaining({
              id: baseCollection.id,
              external_id: "ext-collection-01",
              created_at: expect.any(String),
              updated_at: expect.any(String),
            })
          )
        })
        it("lists collections matching external_id search param", async () => {
          const response = await api.get(
            "/store/collections?external_id=ext-collection-01",
            storeHeaders
          )

          expect(response.data).toEqual({
            collections: [
              expect.objectContaining({
                id: baseCollection.id,
                external_id: "ext-collection-01",
                created_at: expect.any(String),
                updated_at: expect.any(String),
              }),
            ],
            count: 1,
            limit: 10,
            offset: 0,
          })
        })
        it("lists collections", async () => {
          const response = await api.get("/store/collections", storeHeaders)

          expect(response.data).toEqual({
            collections: [
              expect.objectContaining({
                id: baseCollection2.id,
                created_at: expect.any(String),
                updated_at: expect.any(String),
              }),
              expect.objectContaining({
                id: baseCollection1.id,
                created_at: expect.any(String),
                updated_at: expect.any(String),
              }),
              expect.objectContaining({
                id: baseCollection.id,
                external_id: "ext-collection-01",
                created_at: expect.any(String),
                updated_at: expect.any(String),
              }),
            ],
            count: 3,
            limit: 10,
            offset: 0,
          })
        })
      it("does not expand unpublished products on a collection", async () => {
        await seed(baseCollection.id)

        const response = await api.get(
          `/store/collections/${baseCollection.id}?fields=id,products.title`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(titlesOf(response.data.collection)).toEqual([
          "published product",
        ])
      })
      it("does not expand unpublished products when listing collections", async () => {
        await seed(baseCollection.id)

        const response = await api.get(
          "/store/collections?fields=id,title,products.title",
          storeHeaders
        )

        const collection = response.data.collections.find(
          (c) => c.id === baseCollection.id
        )
        expect(titlesOf(collection)).toEqual(["published product"])
      })
      it("does not expand products outside the publishable key's sales channels", async () => {
        await seed(baseCollection.id)

        const response = await api.get(
          `/store/collections/${baseCollection.id}?fields=*products`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(titlesOf(response.data.collection)).toEqual([
          "published product",
        ])
      })
}
