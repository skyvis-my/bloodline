import { it } from "node:test"
import qs from "qs"
import { expect } from "expect"

const childIdsOf = category => (category?.category_children ?? []).map(child => child.id)

export function cases({api,adminHeaders,type1,storeHeaders,storeHeadersWithCustomer,baseCollection,baseCollection1,baseCollection2,productCategory1,productCategory2,parent,publicChild,childOfInternal}) {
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
        it("should return 404 when trying to fetch a cart that does not exist", async () => {
          const response = await api
            .get(`/store/carts/fake`, storeHeadersWithCustomer)
            .catch((e) => e)

          expect(response.response.status).toEqual(404)
        })
      it("returns the external_id on id lookups", async () => {
        const response = await api.get(
          `/store/product-categories/${productCategory1.id}`,
          storeHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.product_category).toEqual(
          expect.objectContaining({
            id: productCategory1.id,
            external_id: "ext-id-1",
          })
        )
      })
      it("it filters on the external_id field", async () => {
        const searchParam = qs.stringify({
          external_id: "ext-id-2",
        })

        const response = await api.get(
          `/store/product-categories?${searchParam}`,
          storeHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.product_categories).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: productCategory2.id,
              external_id: "ext-id-2",
            }),
          ])
        )
      })
      it("returns 404 when the category does not exist", async () => {
        const response = await api
          .get(`/store/product-categories/pcat_doesnotexist`, storeHeaders)
          .catch((e) => e.response)

        expect(response.status).toEqual(404)
        expect(response.data.message).toEqual(
          "Product category with id: pcat_doesnotexist was not found"
        )
      })
      it("does not return hidden children when listing categories", async () => {
        const response = await api.get(
          "/store/product-categories",
          storeHeaders
        )

        expect(response.status).toEqual(200)
        const listed = response.data.product_categories.find(
          (c) => c.id === parent.id
        )
        expect(childIdsOf(listed)).toEqual([publicChild.id])
      })
      it("does not return a hidden parent when listing categories", async () => {
        const response = await api.get(
          "/store/product-categories",
          storeHeaders
        )

        expect(response.status).toEqual(200)
        const listed = response.data.product_categories.find(
          (c) => c.id === childOfInternal.id
        )
        expect(listed.parent_category).toBeFalsy()
      })
      it("does not return hidden children when retrieving a category", async () => {
        const response = await api.get(
          `/store/product-categories/${parent.id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(childIdsOf(response.data.product_category)).toEqual([
          publicChild.id,
        ])
      })
      it("does not return a hidden parent when retrieving a category", async () => {
        const response = await api.get(
          `/store/product-categories/${childOfInternal.id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.product_category.parent_category).toBeFalsy()
      })
      it("returns a list of product tags", async () => {
        const res = await api.get("/admin/product-tags", adminHeaders)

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
      it("returns a list of product tags matching free text search param", async () => {
        const res = await api.get("/admin/product-tags?q=1", adminHeaders)

        expect(res.status).toEqual(200)
        expect(res.data.product_tags.length).toEqual(1)
        expect(res.data.product_tags).toEqual(
          expect.arrayContaining([expect.objectContaining({ value: "test1" })])
        )
      })
      it("returns a list of product tags matching external_id search param", async () => {
        const res = await api.get(
          "/admin/product-tags?external_id[]=ext-test-01",
          adminHeaders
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
      it("returns a list of product types", async () => {
        const res = await api.get("/admin/product-types", adminHeaders)

        expect(res.status).toEqual(200)
        expect(res.data.product_types).toEqual(
          expect.arrayContaining([
            {
              id: expect.stringMatching(/ptyp_.{24}/),
              value: "test1",
              external_id: "ext-test-01",
              created_at: expect.any(String),
              updated_at: expect.any(String),
              metadata: null,
            },
            {
              id: expect.stringMatching(/ptyp_.{24}/),
              value: "test2",
              external_id: null,
              created_at: expect.any(String),
              updated_at: expect.any(String),
              metadata: null,
            },
          ])
        )
      })
      it("returns a list of product types matching external_id search param", async () => {
        const res = await api.get(
          "/admin/product-types?external_id=ext-test-01",
          adminHeaders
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
        const res = await api.get("/admin/product-types?q=test1", adminHeaders)

        expect(res.status).toEqual(200)

        // The value of the type should match the search param
        expect(res.data.product_types).toEqual([
          {
            id: expect.stringMatching(/ptyp_.{24}/),
            value: "test1",
            external_id: "ext-test-01",
            created_at: expect.any(String),
            updated_at: expect.any(String),
            metadata: null,
          },
        ])
      })
      it("returns a product type", async () => {
        const res = await api.get(
          `/admin/product-types/${type1.id}`,
          adminHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.product_type).toEqual({
          id: expect.stringMatching(/ptyp_.{24}/),
          value: "test1",
          external_id: "ext-test-01",
          created_at: expect.any(String),
          updated_at: expect.any(String),
          metadata: null,
        })
      })
      it("lists collections", async () => {
        const response = await api.get("/admin/collections", adminHeaders)

        expect(response.data).toEqual(
          expect.objectContaining({
            count: 3,
            limit: 10,
            offset: 0,
            collections: expect.arrayContaining([
              {
                id: baseCollection.id,
                created_at: expect.any(String),
                external_id: "ext-collection-01",
                updated_at: expect.any(String),
                handle: "test-collection",
                metadata: null,
                title: "test-collection",
              },
              {
                id: baseCollection1.id,
                created_at: expect.any(String),
                external_id: null,
                updated_at: expect.any(String),
                handle: "test-collection1",
                metadata: null,
                title: "test-collection1",
              },
              {
                id: baseCollection2.id,
                created_at: expect.any(String),
                external_id: null,
                updated_at: expect.any(String),
                handle: "test-collection2",
                metadata: null,
                title: "test-collection2",
              },
            ]),
          })
        )
      })
      it("filters collections by title", async () => {
        const response = await api.get(
          "/admin/collections?title=test-collection",
          adminHeaders
        )

        expect(response.data).toEqual(
          expect.objectContaining({
            count: 1,
            collections: expect.arrayContaining([
              {
                id: baseCollection.id,
                created_at: expect.any(String),
                external_id: "ext-collection-01",
                updated_at: expect.any(String),
                handle: "test-collection",
                metadata: null,
                title: "test-collection",
              },
            ]),
          })
        )
      })
      it("filters collection by external_id", async () => {
        const response = await api.get(
          "/admin/collections?external_id=ext-collection-01",
          adminHeaders
        )

        expect(response.data).toEqual(
          expect.objectContaining({
            count: 1,
            collections: expect.arrayContaining([
              {
                id: baseCollection.id,
                created_at: expect.any(String),
                external_id: "ext-collection-01",
                updated_at: expect.any(String),
                handle: "test-collection",
                metadata: null,
                title: "test-collection",
              },
            ]),
          })
        )
      })
      it("gets collection", async () => {
        const response = await api.get(
          `/admin/collections/${baseCollection.id}`,
          adminHeaders
        )

        expect(response.data).toEqual(
          expect.objectContaining({
            collection: expect.objectContaining({
              id: baseCollection.id,
              created_at: expect.any(String),
              updated_at: expect.any(String),
            }),
          })
        )
      })
}
