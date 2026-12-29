import { beforeEach, it } from "node:test"
import { expect } from "expect"

export function collectionWrites({api,adminHeaders,prepare}) {
  let baseCollection, baseProduct, baseProduct1
  beforeEach(async () => {
    const fixture = await prepare()
    baseCollection = fixture.collection
    baseProduct = fixture.products[0]
    baseProduct1 = fixture.products[1]
  })
      it("creates a collection", async () => {
        const response = await api.post(
          "/admin/collections",
          {
            title: "New collection",
            handle: "test-new-collection",
            external_id: "ext-collection-new",
          },
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual({
          collection: {
            id: expect.stringMatching(/^pcol_*/),
            title: "New collection",
            handle: "test-new-collection",
            external_id: "ext-collection-new",
            created_at: expect.any(String),
            updated_at: expect.any(String),
            metadata: null,
          },
        })
      })
      it("updates a collection", async () => {
        const response = await api.post(
          `/admin/collections/${baseCollection.id}`,
          {
            title: "test collection creation",
            handle: "test-handle-creation",
          },
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual(
          expect.objectContaining({
            collection: {
              id: expect.stringMatching(/^pcol_*/),
              title: "test collection creation",
              handle: "test-handle-creation",
              external_id: "ext-collection-01",
              created_at: expect.any(String),
              updated_at: expect.any(String),
              metadata: null,
            },
          })
        )
      })
      it("deletes a collection", async () => {
        const response = await api.delete(
          `/admin/collections/${baseCollection.id}`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual({
          id: baseCollection.id,
          object: "collection",
          deleted: true,
        })
      })
      it("adds products to collection", async () => {
        const response = await api.post(
          `/admin/collections/${baseCollection.id}/products?fields=*products`,
          { add: [baseProduct.id, baseProduct1.id] },
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.collection).toEqual(
          expect.objectContaining({
            id: baseCollection.id,
            created_at: expect.any(String),
            updated_at: expect.any(String),
            products: expect.arrayContaining([
              expect.objectContaining({
                collection_id: baseCollection.id,
                title: "test-product",
              }),
              expect.objectContaining({
                collection_id: baseCollection.id,
                title: "test-product1",
              }),
            ]),
          })
        )
      })
      it("should not remove products from collection when updating collection", async () => {
        const addProductsResponse = await api.post(
          `/admin/collections/${baseCollection.id}/products?fields=*products`,
          { add: [baseProduct.id, baseProduct1.id] },
          adminHeaders
        )

        expect(addProductsResponse.status).toEqual(200)
        expect(addProductsResponse.data.collection).toEqual(
          expect.objectContaining({
            id: baseCollection.id,
            products: expect.arrayContaining([
              expect.objectContaining({
                collection_id: baseCollection.id,
                title: "test-product",
              }),
              expect.objectContaining({
                collection_id: baseCollection.id,
                title: "test-product1",
              }),
            ]),
          })
        )

        const updateCollectionResponse = await api.post(
          `/admin/collections/${baseCollection.id}?fields=*products`,
          { title: "test collection update" },
          adminHeaders
        )

        expect(updateCollectionResponse.status).toEqual(200)
        expect(updateCollectionResponse.data.collection).toEqual(
          expect.objectContaining({
            title: "test collection update",
            products: expect.arrayContaining([
              expect.objectContaining({
                collection_id: baseCollection.id,
                title: "test-product",
              }),
              expect.objectContaining({
                collection_id: baseCollection.id,
                title: "test-product1",
              }),
            ]),
          })
        )
      })
      it("removes products from collection", async () => {
        await api.post(
          `/admin/collections/${baseCollection.id}/products`,
          {
            add: [baseProduct.id, baseProduct1.id],
          },
          adminHeaders
        )

        const response = await api.post(
          `/admin/collections/${baseCollection.id}/products?fields=*products`,
          {
            remove: [baseProduct1.id],
          },
          adminHeaders
        )

        expect(response.data.collection).toEqual(
          expect.objectContaining({
            id: baseCollection.id,
            products: [
              expect.objectContaining({
                collection_id: baseCollection.id,
                title: "test-product",
              }),
            ],
          })
        )

        expect(response.status).toEqual(200)
      })
}
