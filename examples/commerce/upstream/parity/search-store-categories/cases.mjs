import {it} from "node:test"
import {expect} from "expect"
import qs from "qs"

export function cases({api,adminHeaders,storeHeaders,createCategory,createProduct,retailChannel,wholesaleChannel,
  productCategory1,productCategory2,parent,publicChild,internalChild,inactiveChild,internalParent,childOfInternal}) {
      // Upstream declares these helpers inside the two describes that use them. The pinned
      // bodies are lifted verbatim into one suite, so the helpers move above the first case.
      const childIdsOf = (category) =>
        (category?.category_children ?? []).map((child) => child.id)

      const titlesOf = (category) =>
        (category?.products ?? []).map((product) => product.title).sort()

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
      it.each([
        ["inactive", { is_active: false, is_internal: false }],
        ["internal", { is_active: true, is_internal: true }],
      ])("returns 404 for an %s category", async (_, flags) => {
        const category = await createCategory({ name: "hidden", ...flags }, [])

        const response = await api
          .get(`/store/product-categories/${category.id}`, storeHeaders)
          .catch((e) => e.response)

        expect(response.status).toEqual(404)
        expect(response.data.message).toEqual(
          `Product category with id: ${category.id} was not found`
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
      it("does not expand unpublished products on a category", async () => {
        const draft = await createProduct("draft product", "draft")
        const published = await createProduct("published product", "published")
        const wholesale = await createProduct(
          "wholesale product",
          "published",
          wholesaleChannel.id
        )
        const category = await createCategory(
          { name: "published-products", is_internal: false, is_active: true },
          [draft.id, published.id, wholesale.id]
        )

        const response = await api.get(
          `/store/product-categories/${category.id}?fields=id,products.title`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(titlesOf(response.data.product_category)).toEqual([
          "published product",
        ])
      })
      it("does not expand unpublished products through category_children", async () => {
        const draft = await createProduct("draft product", "draft")
        const published = await createProduct("published product", "published")
        const wholesale = await createProduct(
          "wholesale product",
          "published",
          wholesaleChannel.id
        )
        const parent = await createCategory(
          { name: "parent", is_internal: false, is_active: true },
          []
        )
        const child = await createCategory(
          {
            name: "child",
            is_internal: false,
            is_active: true,
            parent_category_id: parent.id,
          },
          [draft.id, published.id, wholesale.id]
        )

        const response = await api.get(
          `/store/product-categories/${parent.id}?fields=id,category_children.id,category_children.products.title`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        const children = response.data.product_category.category_children
        expect(children.find((c) => c.id === child.id)).toBeDefined()
        expect(titlesOf(children.find((c) => c.id === child.id))).toEqual([
          "published product",
        ])
      })
      it("does not expand unpublished products when listing categories", async () => {
        const draft = await createProduct("draft product", "draft")
        const published = await createProduct("published product", "published")
        const wholesale = await createProduct(
          "wholesale product",
          "published",
          wholesaleChannel.id
        )
        const category = await createCategory(
          { name: "listed", is_internal: false, is_active: true },
          [draft.id, published.id, wholesale.id]
        )

        const response = await api.get(
          "/store/product-categories?fields=id,products.title",
          storeHeaders
        )

        const listed = response.data.product_categories.find(
          (c) => c.id === category.id
        )
        expect(titlesOf(listed)).toEqual(["published product"])
      })
}
