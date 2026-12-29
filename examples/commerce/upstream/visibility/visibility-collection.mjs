import {it} from "node:test"
import {expect} from "expect"
export function cases({api,storeHeaders,baseCollection,seed}) {
      const titlesOf = (collection) =>
        (collection?.products ?? []).map((product) => product.title).sort()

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
