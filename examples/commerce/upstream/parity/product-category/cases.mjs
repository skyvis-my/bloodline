import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,shippingProfile,productCategory,productCategoryParent,productCategory1,productCategory2,productCategoryChild,productCategoryChild0,productCategoryChild1,productCategoryChild2,productCategoryChild3}) {
      it("gets product category with children tree and parent", async () => {
        // BREAKING: To get the category children, the query param include_descendants_tree must be used
        const path = `/admin/product-categories/${productCategory.id}?include_descendants_tree=true`

        const response = await api.get(path, adminHeaders)

        expect(response.data.product_category).toEqual(
          expect.objectContaining({
            id: productCategory.id,
            name: productCategory.name,
            handle: productCategory.handle,
            external_id: productCategory.external_id,
            parent_category_id: productCategoryParent.id,
            category_children: [
              expect.objectContaining({
                id: productCategoryChild.id,
                name: productCategoryChild.name,
                handle: productCategoryChild.handle,
                category_children: [
                  expect.objectContaining({
                    id: productCategoryChild1.id,
                    name: productCategoryChild1.name,
                    handle: productCategoryChild1.handle,
                    category_children: [],
                  }),
                  expect.objectContaining({
                    id: productCategoryChild2.id,
                    name: productCategoryChild2.name,
                    handle: productCategoryChild2.handle,
                    category_children: [],
                  }),
                ],
              }),
            ],
          })
        )

        expect(response.status).toEqual(200)
      })
      it("gets a category with children sorted by rank", async () => {
        const path = `/admin/product-categories/${productCategoryChild.id}?include_descendants_tree=true`
        let response = await api.get(path, adminHeaders)

        expect(response.status).toEqual(200)
        expect(response.data.product_category).toEqual(
          expect.objectContaining({
            id: productCategoryChild.id,
            parent_category_id: productCategory.id,
            category_children: [
              expect.objectContaining({
                id: productCategoryChild1.id,
                handle: productCategoryChild1.handle,
              }),
              expect.objectContaining({
                id: productCategoryChild2.id,
                handle: productCategoryChild2.handle,
              }),
            ],
          })
        )

        await api.post(
          `/admin/product-categories/${productCategoryChild2.id}`,
          { rank: 0 },
          adminHeaders
        )

        response = await api.get(path, adminHeaders)
        expect(response.status).toEqual(200)
        expect(response.data.product_category).toEqual(
          expect.objectContaining({
            id: productCategoryChild.id,
            parent_category_id: productCategory.id,
            category_children: [
              expect.objectContaining({
                id: productCategoryChild2.id,
                handle: productCategoryChild2.handle,
              }),
              expect.objectContaining({
                id: productCategoryChild1.id,
                handle: productCategoryChild1.handle,
              }),
            ],
          })
        )
      })
      it("gets the metadata of a category", async () => {
        await api.post(
          `/admin/product-categories/${productCategory.id}`,
          {
            metadata: {
              test: "test",
            },
          },
          adminHeaders
        )

        const response = await api.get(
          `/admin/product-categories/${productCategory.id}`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.product_category.metadata).toEqual({
          test: "test",
        })
      })
      it("should correctly query categories by q", async () => {
        const categoryOne = (
          await api.post(
            "/admin/product-categories",
            {
              name: "Category One",
            },
            adminHeaders
          )
        ).data.product_category

        const categoryTwo = (
          await api.post(
            "/admin/product-categories",
            {
              name: "Category Two",
              parent_category_id: categoryOne.id,
            },
            adminHeaders
          )
        ).data.product_category

        const categoryThree = (
          await api.post(
            "/admin/product-categories",
            {
              name: "Category Three",
              parent_category_id: categoryTwo.id,
            },
            adminHeaders
          )
        ).data.product_category

        await api.post(
          "/admin/product-categories",
          {
            name: "Something different",
          },
          adminHeaders
        )

        const response = await api.get(
          "/admin/product-categories?q=Category",
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.product_categories).toHaveLength(3)
        expect(response.data.product_categories).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: categoryOne.id,
              name: "Category One",
            }),
            expect.objectContaining({
              id: categoryTwo.id,
              name: "Category Two",
            }),
            expect.objectContaining({
              id: categoryThree.id,
              name: "Category Three",
            }),
          ])
        )
      })
      it("should query all categories if q is empty", async () => {
        const response = await api.get(
          "/admin/product-categories?q=",
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.product_categories).toHaveLength(7) // created in beforeEach
      })
      it("gets list of product category with immediate children and parents", async () => {
        // BREAKING: To get the children tree, the query param include_descendants_tree must be used
        const path = `/admin/product-categories?limit=7`

        const response = await api.get(path, adminHeaders)

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(7)
        expect(response.data.offset).toEqual(0)
        expect(response.data.limit).toEqual(7)

        expect(response.data.product_categories).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: productCategoryChild.id,
              parent_category_id: productCategory.id,
              category_children: [
                expect.objectContaining({
                  id: productCategoryChild0.id,
                  handle: productCategoryChild0.handle,
                }),
                expect.objectContaining({
                  id: productCategoryChild1.id,
                  handle: productCategoryChild1.handle,
                }),
                expect.objectContaining({
                  id: productCategoryChild2.id,
                  handle: productCategoryChild2.handle,
                }),
                expect.objectContaining({
                  id: productCategoryChild3.id,
                  handle: productCategoryChild3.handle,
                }),
              ],
            }),
            expect.objectContaining({
              id: productCategoryParent.id,
              category_children: [
                expect.objectContaining({
                  id: productCategory.id,
                  handle: productCategory.handle,
                }),
              ],
            }),
            expect.objectContaining({
              id: productCategoryChild2.id,
              parent_category_id: productCategoryChild.id,
              category_children: [],
              handle: productCategoryChild2.handle,
            }),
            expect.objectContaining({
              id: productCategory.id,
              parent_category_id: productCategoryParent.id,
              category_children: [
                expect.objectContaining({
                  id: productCategoryChild.id,
                  handle: productCategoryChild.handle,
                }),
              ],
            }),
            expect.objectContaining({
              id: productCategoryChild0.id,
              parent_category_id: productCategoryChild.id,
              category_children: [],
              handle: productCategoryChild0.handle,
            }),
            expect.objectContaining({
              id: productCategoryChild1.id,
              parent_category_id: productCategoryChild.id,
              category_children: [],
              handle: productCategoryChild1.handle,
            }),
            expect.objectContaining({
              id: productCategoryChild2.id,
              parent_category_id: productCategoryChild.id,
              category_children: [],
              handle: productCategoryChild2.handle,
            }),
            expect.objectContaining({
              id: productCategoryChild3.id,
              parent_category_id: productCategoryChild.id,
              category_children: [],
              handle: productCategoryChild3.handle,
            }),
          ])
        )
      })
      it("gets list of product category with immediate children and parents", async () => {
        const path = `/admin/product-categories?include_descendants_tree=true`
        const newChild = (
          await api.post(
            "/admin/product-categories",
            {
              name: "cotton",
              parent_category_id: productCategory.id,
            },
            adminHeaders
          )
        ).data.product_category

        let response = await api.get(path, adminHeaders)

        expect(response.status).toEqual(200)
        expect(response.data.product_categories).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: productCategoryParent.id,
              category_children: [
                expect.objectContaining({
                  id: productCategory.id,
                  handle: productCategory.handle,
                  category_children: [
                    expect.objectContaining({
                      id: productCategoryChild.id,
                      parent_category_id: productCategory.id,
                      category_children: [
                        expect.objectContaining({
                          id: productCategoryChild0.id,
                          handle: productCategoryChild0.handle,
                        }),
                        expect.objectContaining({
                          id: productCategoryChild1.id,
                          handle: productCategoryChild1.handle,
                        }),
                        expect.objectContaining({
                          id: productCategoryChild2.id,
                          handle: productCategoryChild2.handle,
                        }),
                        expect.objectContaining({
                          id: productCategoryChild3.id,
                          handle: productCategoryChild3.handle,
                        }),
                      ],
                    }),
                    expect.objectContaining({
                      id: newChild.id,
                      handle: newChild.handle,
                      category_children: [],
                    }),
                  ],
                }),
              ],
            }),
          ])
        )

        await api.post(
          `/admin/product-categories/${productCategoryChild2.id}`,
          { rank: 0 },
          adminHeaders
        )

        await api.post(
          `/admin/product-categories/${newChild.id}`,
          { rank: 0 },
          adminHeaders
        )

        response = await api.get(path, adminHeaders)

        expect(response.status).toEqual(200)
        expect(response.data.product_categories).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: productCategoryParent.id,
              category_children: [
                expect.objectContaining({
                  id: productCategory.id,
                  handle: productCategory.handle,
                  category_children: [
                    expect.objectContaining({
                      id: newChild.id,
                      handle: newChild.handle,
                      category_children: [],
                    }),
                    expect.objectContaining({
                      id: productCategoryChild.id,
                      parent_category_id: productCategory.id,
                      category_children: [
                        expect.objectContaining({
                          id: productCategoryChild2.id,
                          handle: productCategoryChild2.handle,
                        }),
                        expect.objectContaining({
                          id: productCategoryChild0.id,
                          handle: productCategoryChild0.handle,
                        }),
                        expect.objectContaining({
                          id: productCategoryChild1.id,
                          handle: productCategoryChild1.handle,
                        }),

                        expect.objectContaining({
                          id: productCategoryChild3.id,
                          handle: productCategoryChild3.handle,
                        }),
                      ],
                    }),
                  ],
                }),
              ],
            }),
          ])
        )
      })
      it("filters based on whitelisted attributes of the data model", async () => {
        const response = await api.get(
          `/admin/product-categories?is_internal=true&limit=7`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.product_categories[0].id).toEqual(
          productCategory.id
        )
      })
      it("filters based on handle attribute of the data model", async () => {
        const response = await api.get(
          `/admin/product-categories?handle=${productCategory.handle}&limit=2`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.product_categories[0].id).toEqual(
          productCategory.id
        )
      })
      it("should filter by handle and retrieve descendants tree", async () => {
        const response = await api.get(
          `/admin/product-categories?handle=${productCategoryParent.handle}&include_descendants_tree=true`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.product_categories).toEqual([
          expect.objectContaining({
            id: productCategoryParent.id,
            handle: productCategoryParent.handle,
            category_children: [
              expect.objectContaining({
                id: productCategory.id,
                handle: productCategory.handle,
                category_children: [
                  expect.objectContaining({
                    id: productCategoryChild.id,
                    handle: productCategoryChild.handle,
                  }),
                ],
              }),
            ],
          }),
        ])
      })
      it("filters based on free text on name and handle columns", async () => {
        const response = await api.get(
          `/admin/product-categories?q=men&limit=1`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.product_categories[0].id).toEqual(
          productCategoryParent.id
        )
      })
      it("filters based on external id", async () => {
        const response = await api.get(
          `/admin/product-categories?external_id=${productCategory.external_id}`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.product_categories).toHaveLength(1)
        expect(response.data.product_categories[0].id).toEqual(
          productCategory.id
        )
      })
      it("filters based on parent category", async () => {
        const response = await api.get(
          `/admin/product-categories?parent_category_id=${productCategoryParent.id}&limit=7`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.product_categories[0].id).toEqual(
          productCategory.id
        )

        const nullCategoryResponse = await api
          .get(
            `/admin/product-categories?parent_category_id=null`,
            adminHeaders
          )
          .catch((e) => e)

        expect(nullCategoryResponse.status).toEqual(200)
        expect(nullCategoryResponse.data.count).toEqual(1)
        expect(nullCategoryResponse.data.product_categories[0].id).toEqual(
          productCategoryParent.id
        )
      })
      it("adds all descendants to categories in a nested way", async () => {
        const response = await api.get(
          `/admin/product-categories?parent_category_id=null&include_descendants_tree=true&limit=7`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.product_categories).toEqual([
          expect.objectContaining({
            id: productCategoryParent.id,
            rank: 0,
            handle: productCategoryParent.handle,
            category_children: [
              expect.objectContaining({
                id: productCategory.id,
                rank: 0,
                handle: productCategory.handle,
                category_children: [
                  expect.objectContaining({
                    id: productCategoryChild.id,
                    category_children: [
                      expect.objectContaining({
                        id: productCategoryChild0.id,
                        category_children: [],
                        handle: productCategoryChild0.handle,
                      }),
                      expect.objectContaining({
                        id: productCategoryChild1.id,
                        category_children: [],
                        handle: productCategoryChild1.handle,
                      }),
                      expect.objectContaining({
                        id: productCategoryChild2.id,
                        category_children: [],
                        handle: productCategoryChild2.handle,
                      }),
                      expect.objectContaining({
                        id: productCategoryChild3.id,
                        category_children: [],
                        handle: productCategoryChild3.handle,
                      }),
                    ],
                  }),
                ],
              }),
            ],
          }),
        ])
      })
      it("adds all ancestors to categories in a nested way", async () => {
        const response = await api.get(
          `/admin/product-categories/${productCategoryChild1.id}?include_ancestors_tree=true`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.product_category).toEqual(
          expect.objectContaining({
            id: productCategoryChild1.id,
            name: "child1",
            parent_category: expect.objectContaining({
              id: productCategoryChild.id,
              name: "cashmere",
              rank: 0,
              parent_category: expect.objectContaining({
                id: productCategory.id,
                name: "sweater",
                rank: 0,
                parent_category: expect.objectContaining({
                  id: productCategoryParent.id,
                  name: "Mens",
                  rank: 0,
                }),
              }),
            }),
          })
        )
      })
      it("throws an error if required fields are missing", async () => {
        const error = await api
          .post(`/admin/product-categories`, {}, adminHeaders)
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
        expect(error.response.data.type).toEqual("invalid_data")
      })
      it("successfully creates a product category", async () => {
        const payload = {
          name: "test",
          handle: "test",
          is_internal: true,
          parent_category_id: productCategory.id,
          description: "test",
        }

        const response = await api.post(
          `/admin/product-categories`,
          payload,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual(
          expect.objectContaining({
            product_category: expect.objectContaining({
              name: payload.name,
              description: payload.description,
              handle: payload.handle,
              is_internal: payload.is_internal,
              is_active: false,
              created_at: expect.any(String),
              updated_at: expect.any(String),
              parent_category: expect.objectContaining({
                id: productCategory.id,
              }),
              category_children: [],
              rank: 0,
            }),
          })
        )
      })
      it("successfully creates a product category with an external id", async () => {
        const payload = {
          name: "test",
          handle: "test",
          is_internal: true,
          parent_category_id: productCategory.id,
          description: "test",
          external_id: "ext-id-0",
        }

        const response = await api.post(
          `/admin/product-categories`,
          payload,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual(
          expect.objectContaining({
            product_category: expect.objectContaining({
              name: payload.name,
              description: payload.description,
              handle: payload.handle,
              is_internal: payload.is_internal,
              is_active: false,
              external_id: payload.external_id,
              created_at: expect.any(String),
              updated_at: expect.any(String),
              parent_category: expect.objectContaining({
                id: productCategory.id,
              }),
              category_children: [],
              rank: 0,
            }),
          })
        )
      })
      it("successfully creates a product category with a rank", async () => {
        const payload = {
          name: "test",
          handle: "test",
          is_internal: true,
          parent_category_id: productCategoryParent.id,
        }

        const response = await api.post(
          `/admin/product-categories`,
          payload,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual(
          expect.objectContaining({
            product_category: expect.objectContaining({
              name: payload.name,
              handle: payload.handle,
              is_internal: payload.is_internal,
              is_active: false,
              created_at: expect.any(String),
              updated_at: expect.any(String),
              parent_category_id: productCategoryParent.id,
              category_children: [],
              rank: 1,
            }),
          })
        )
      })
      it("root parent returns children correctly on creating new category", async () => {
        const response = await api.post(
          `/admin/product-categories`,
          {
            name: "last descendant",
            parent_category_id: productCategory.id,
            description: "last descendant",
          },
          adminHeaders
        )

        const lastDescendant = response.data.product_category

        // BREAKING: To get the category children, the query param include_descendants_tree must be used
        const path = `/admin/product-categories/${productCategoryParent.id}?include_descendants_tree=true`

        const parentResponse = await api.get(path, adminHeaders)

        expect(parentResponse.data.product_category).toEqual(
          expect.objectContaining({
            id: productCategoryParent.id,
            category_children: [
              expect.objectContaining({
                id: productCategory.id,
                category_children: [
                  expect.objectContaining({
                    id: lastDescendant.id,
                    category_children: [],
                  }),
                ],
              }),
            ],
          })
        )
      })
      it("returns successfully with an invalid ID", async () => {
        const err = await api
          .delete(`/admin/product-categories/invalid-id`, adminHeaders)
          .catch((e) => e)

        expect(err.response.status).toEqual(404)
      })
      it("throws a not allowed error for a category with children", async () => {
        const error = await api
          .delete(
            `/admin/product-categories/${productCategoryParent.id}`,
            adminHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
        expect(error.response.data.type).toEqual("not_allowed")
        expect(error.response.data.message).toEqual(
          `Deleting ProductCategory (${productCategoryParent.id}) with category children is not allowed`
        )
      })
      it("deletes a product category with no children successfully", async () => {
        const deleteResponse = await api.delete(
          `/admin/product-categories/${productCategoryChild2.id}`,
          adminHeaders
        )

        expect(deleteResponse.status).toEqual(200)
        expect(deleteResponse.data.id).toEqual(productCategoryChild2.id)
        expect(deleteResponse.data.deleted).toBeTruthy()
        expect(deleteResponse.data.object).toEqual("product_category")

        const errorFetchingDeleted = await api
          .get(
            `/admin/product-categories/${productCategoryChild2.id}`,
            adminHeaders
          )
          .catch((e) => e)

        expect(errorFetchingDeleted.response.status).toEqual(404)
      })
      it("deleting a product category reorders siblings accurately", async () => {
        const deleteResponse = await api.delete(
          `/admin/product-categories/${productCategoryChild2.id}`,
          adminHeaders
        )

        expect(deleteResponse.status).toEqual(200)
        const siblingsResponse = await api
          .get(
            `/admin/product-categories?parent_category_id=${productCategoryChild.id}`,
            adminHeaders
          )
          .catch((e) => e)

        expect(siblingsResponse.data.product_categories).toEqual([
          expect.objectContaining({
            id: productCategoryChild3.id,
            rank: 0,
          }),
        ])
      })
      it("throws an error if rank is negative", async () => {
        const error = await api
          .post(
            `/admin/product-categories/not-found-id`,
            {
              rank: -1,
            },
            adminHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
        expect(error.response.data.type).toEqual("invalid_data")
      })
      it("successfully updates a product category", async () => {
        const response = await api.post(
          `/admin/product-categories/${productCategoryChild2.id}`,
          {
            name: "test",
            handle: "test",
            is_internal: true,
            is_active: true,
            external_id: "ext-id-2",
            parent_category_id: productCategory.id,
          },
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual(
          expect.objectContaining({
            product_category: expect.objectContaining({
              name: "test",
              handle: "test",
              is_internal: true,
              is_active: true,
              created_at: expect.any(String),
              updated_at: expect.any(String),
              parent_category_id: productCategory.id,
              category_children: [],
              rank: 1,
              external_id: "ext-id-2",
            }),
          })
        )
      })
      it("root parent returns children correctly on updating new category", async () => {
        await api.post(
          `/admin/product-categories/${productCategoryChild.id}`,
          {
            parent_category_id: productCategory.id,
          },
          adminHeaders
        )

        // BREAKING: To get the category children, the query param include_descendants_tree must be used
        const path = `/admin/product-categories/${productCategoryParent.id}?include_descendants_tree=true`

        const parentResponse = await api.get(path, adminHeaders)

        expect(parentResponse.data.product_category).toEqual(
          expect.objectContaining({
            id: productCategoryParent.id,
            category_children: [
              expect.objectContaining({
                id: productCategory.id,
                rank: 0,
                category_children: [
                  expect.objectContaining({
                    id: productCategoryChild.id,
                    rank: 0,
                  }),
                ],
              }),
              expect.objectContaining({
                id: productCategory1.id,
                category_children: [],
                rank: 1,
              }),
              expect.objectContaining({
                id: productCategory2.id,
                category_children: [],
                rank: 2,
              }),
            ],
          })
        )
      })
      it("when parent is updated, rank is updated to elements count + 1", async () => {
        const response = await api.post(
          `/admin/product-categories/${productCategoryChild1.id}`,
          {
            parent_category_id: productCategoryParent.id,
          },
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual(
          expect.objectContaining({
            product_category: expect.objectContaining({
              parent_category_id: productCategoryParent.id,
              rank: 3,
            }),
          })
        )
      })
      it("when parent is updated with rank, rank accurately updated", async () => {
        const response = await api.post(
          `/admin/product-categories/${productCategoryChild1.id}`,
          {
            parent_category_id: productCategoryParent.id,
            rank: 0,
          },
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual(
          expect.objectContaining({
            product_category: expect.objectContaining({
              parent_category_id: productCategoryParent.id,
              rank: 0,
            }),
          })
        )
      })
      it("when only rank is updated, rank should be updated", async () => {
        const response = await api.post(
          `/admin/product-categories/${productCategoryChild1.id}`,
          {
            rank: 0,
          },
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual(
          expect.objectContaining({
            product_category: expect.objectContaining({
              rank: 0,
            }),
          })
        )
      })
      it("when rank is greater than list count, rank is updated to elements count + 1", async () => {
        const response = await api.post(
          `/admin/product-categories/${productCategoryChild1.id}`,
          {
            rank: 99,
          },
          adminHeaders
        )

        expect(response.data).toEqual(
          expect.objectContaining({
            product_category: expect.objectContaining({
              rank: 3,
            }),
          })
        )
      })
      it("when rank is updated, it accurately updates sibling ranks", async () => {
        await api.post(
          `/admin/product-categories/${productCategoryChild2.id}`,
          {
            rank: 0,
          },
          adminHeaders
        )

        const parentResponse = await api.get(
          `/admin/product-categories/${productCategoryChild2.parent_category_id}`,
          adminHeaders
        )

        expect(parentResponse.data.product_category).toEqual(
          expect.objectContaining({
            id: productCategoryChild2.parent_category_id,
            category_children: expect.arrayContaining([
              expect.objectContaining({
                id: productCategoryChild2.id,
                rank: 0,
              }),
              expect.objectContaining({
                id: productCategoryChild0.id,
                rank: 1,
              }),
              expect.objectContaining({
                id: productCategoryChild1.id,
                rank: 2,
              }),
              expect.objectContaining({
                id: productCategoryChild3.id,
                rank: 3,
              }),
            ]),
          })
        )
      })
      it("successfully updates a product category", async () => {
        const product1Response = await api.post(
          "/admin/products",
          {
            title: "product 1",
            options: [{ title: "size", values: ["x", "l"] }],
            categories: [{ id: productCategory.id }],
            shipping_profile_id: shippingProfile.id,
          },
          adminHeaders
        )

        const product2Response = await api.post(
          "/admin/products",
          {
            title: "product 2",
            options: [{ title: "color", values: ["r", "g"] }],
            shipping_profile_id: shippingProfile.id,
          },
          adminHeaders
        )

        const categoryResponse = await api.post(
          `/admin/product-categories/${productCategory.id}/products`,
          {
            remove: [product1Response.data.product.id],
            add: [product2Response.data.product.id],
          },
          adminHeaders
        )

        const productsInCategoryResponse = await api.get(
          `/admin/products?category_id[]=${productCategory.id}`,
          adminHeaders
        )

        expect(categoryResponse.status).toEqual(200)
        expect(productsInCategoryResponse.data.products).toEqual([
          expect.objectContaining({
            id: product2Response.data.product.id,
          }),
        ])
      })
}
