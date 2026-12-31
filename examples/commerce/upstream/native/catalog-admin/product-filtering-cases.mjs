// Native Admin product list and detail filtering, pinned verbatim from
// integration-tests/http/__tests__/product/admin/product.spec.ts at 099ee0fc6e36300f7b5d654fbfd157ab573014e9.
// Kept rows are the GET /admin/products filter and field-selection suites (status, type_id,
// id lists, collection_id, tag_id, is_giftcard, price_list_id, sales_channel_id, external_id,
// variants[sku|ean|upc|barcode], q, limit/offset, order, fields) plus the two GET
// /admin/products/:id/variants filter cases. Writes, image rank, batch and variant-option
// suites belong to the other catalog-admin slices.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,getProductFixture,getPricelistFixture,baseProduct,proposedProduct,publishedProduct,baseCollection,publishedCollection,baseType,shippingProfile}) {
        it("returns a list of products with all statuses when no status or invalid status is provided", async () => {
          const res = await api
            .get("/admin/products", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(res.status).toEqual(200)
          expect(res.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: baseProduct.id,
                status: baseProduct.status,
              }),
              expect.objectContaining({
                id: proposedProduct.id,
                status: proposedProduct.status,
              }),
            ])
          )
        })
        it("returns a list of all products when no query is provided", async () => {
          const res = await api
            .get("/admin/products?q=", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(res.status).toEqual(200)
          expect(res.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: baseProduct.id,
              }),
              expect.objectContaining({
                id: proposedProduct.id,
              }),
            ])
          )
        })
        it("returns a list of products where status is proposed", async () => {
          const payload = {
            status: "proposed",
          }

          await api
            .post(`/admin/products/${baseProduct.id}`, payload, adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          const response = await api
            .get("/admin/products?status[]=proposed", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: baseProduct.id,
                status: "proposed",
              }),
            ])
          )
        })
        it("returns a list of products where status is proposed or published", async () => {
          const notExpected = [
            expect.objectContaining({ status: "draft" }),
            expect.objectContaining({ status: "rejected" }),
            expect.objectContaining({
              id: baseProduct.id,
            }),
          ]

          const response = await api
            .get("/admin/products?status[]=published,proposed", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(2)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: proposedProduct.id,
                status: "proposed",
              }),
              expect.objectContaining({
                id: publishedProduct.id,
                status: "published",
              }),
            ])
          )

          for (const notExpect of notExpected) {
            expect(response.data.products).toEqual(
              expect.not.arrayContaining([notExpect])
            )
          }
        })
        it("returns a list of products where type_id is filtered", async () => {
          const response = await api
            .get(`/admin/products?type_id[]=${baseType.id}`, adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(2)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                type_id: baseType.id,
              }),
            ])
          )
        })
        it("returns a list of products where id is a list", async () => {
          const response = await api
            .get(
              `/admin/products?id[]=${baseProduct.id},${proposedProduct.id}`,
              adminHeaders
            )
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(2)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: baseProduct.id,
              }),
              expect.objectContaining({
                id: proposedProduct.id,
              }),
            ])
          )
        })
        it("doesn't expand collection and types", async () => {
          const notExpected = [
            expect.objectContaining({
              collection: expect.any(Object),
              type: expect.any(Object),
            }),
          ]

          // BREAKING: The expand query parameter is no longer supported, instead we use `fields`.
          const response = await api
            .get(
              `/admin/products?status[]=published,proposed&fields=id,status,*tags`,
              adminHeaders
            )
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(2)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: proposedProduct.id,
                status: "proposed",
              }),
              expect.objectContaining({
                id: publishedProduct.id,
                status: "published",
              }),
            ])
          )

          for (const notExpect of notExpected) {
            expect(response.data.products).toEqual(
              expect.not.arrayContaining([notExpect])
            )
          }
        })
        it("returns a list of products with free text query and limit", async () => {
          const response = await api
            .get("/admin/products?q=t&limit=2", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products.length).toEqual(2)
        })
        it("returns a list of products with free text query including variant prices", async () => {
          const response = await api
            .get(`/admin/products?q=${baseProduct.description}`, adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          const expectedVariantPrices = response.data.products[0].variants
            .map((v) => v.prices)
            .flat(1)

          expect(response.status).toEqual(200)
          expect(expectedVariantPrices).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: expect.stringMatching(/^price_*/),
              }),
              expect.objectContaining({
                id: expect.stringMatching(/^price_*/),
              }),
              expect.objectContaining({
                id: expect.stringMatching(/^price_*/),
              }),
            ])
          )
        })
        it("returns a list of products with free text query and offset", async () => {
          const response = await api
            .get("/admin/products?q=t&offset=1", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products.length).toEqual(2)
        })
        it("returns a list of products in collection", async () => {
          const notExpected = [
            expect.objectContaining({ collection_id: publishedCollection.id }),
          ]

          const response = await api
            .get(
              `/admin/products?collection_id[]=${baseCollection.id}`,
              adminHeaders
            )
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(1)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: baseProduct.id,
                collection_id: baseCollection.id,
              }),
            ])
          )

          for (const notExpect of notExpected) {
            expect(response.data.products).toEqual(
              expect.not.arrayContaining([notExpect])
            )
          }
        })
        it("returns a list of products with tags", async () => {
          const response = await api.get(
            `/admin/products?tag_id[]=${baseProduct.tags[0].id}`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(2)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: baseProduct.id,
                tags: expect.arrayContaining([
                  expect.objectContaining({ id: baseProduct.tags[0].id }),
                ]),
              }),
              expect.objectContaining({
                id: publishedProduct.id,
                // It should be the same tag instance in both products
                tags: expect.arrayContaining([
                  expect.objectContaining({ id: baseProduct.tags[0].id }),
                ]),
              }),
            ])
          )
        })
        it("returns a list of products with tags in a collection", async () => {
          const response = await api.get(
            `/admin/products?collection_id[]=${baseCollection.id}&tag_id[]=${baseProduct.tags[0].id}`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(1)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: baseProduct.id,
                collection_id: baseCollection.id,
                tags: expect.arrayContaining([
                  expect.objectContaining({ id: baseProduct.tags[0].id }),
                ]),
              }),
            ])
          )
        })
        it("returns a list of products with only giftcard in list", async () => {
          const payload = {
            title: "Test Giftcard",
            is_giftcard: true,
            description: "test-giftcard-description",
            options: [{ title: "Denominations", values: ["100"] }],
            shipping_profile_id: shippingProfile.id,
            variants: [
              {
                title: "Test variant",
                prices: [{ currency_code: "usd", amount: 100 }],
                options: {
                  Denominations: "100",
                },
              },
            ],
          }

          await api
            .post("/admin/products", payload, adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          const response = await api
            .get("/admin/products?is_giftcard=true", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.data.products).toEqual(
            expect.not.arrayContaining([
              expect.objectContaining({ is_giftcard: false }),
            ])
          )

          expect(response.status).toEqual(200)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                title: "Test Giftcard",
                id: expect.stringMatching(/^prod_*/),
                is_giftcard: true,
                description: "test-giftcard-description",
                // profile_id: expect.stringMatching(/^sp_*/),
                options: expect.arrayContaining([
                  expect.objectContaining({
                    title: "Denominations",
                    values: expect.arrayContaining([
                      expect.objectContaining({ value: "100" }),
                    ]),
                    id: expect.stringMatching(/^opt_*/),
                    created_at: expect.any(String),
                    updated_at: expect.any(String),
                  }),
                ]),
                variants: expect.arrayContaining([
                  expect.objectContaining({
                    title: "Test variant",
                    id: expect.stringMatching(/^variant_*/),
                    product_id: expect.stringMatching(/^prod_*/),
                    created_at: expect.any(String),
                    updated_at: expect.any(String),
                    prices: expect.arrayContaining([
                      expect.objectContaining({
                        id: expect.any(String),
                        currency_code: "usd",
                        amount: 100,
                        variant_id: expect.stringMatching(/^variant_*/),
                        created_at: expect.any(String),
                        updated_at: expect.any(String),
                      }),
                    ]),
                    options: expect.arrayContaining([
                      expect.objectContaining({
                        id: expect.stringMatching(/^optval_*/),
                        value: "100",
                      }),
                    ]),
                  }),
                ]),
                created_at: expect.any(String),
                updated_at: expect.any(String),
              }),
            ])
          )
        })
        it("returns a list of products not containing a giftcard in list", async () => {
          const payload = {
            title: "Test Giftcard",
            options: [{ title: "Denominations", values: ["100"] }],
            is_giftcard: true,
            description: "test-giftcard-description",
            shipping_profile_id: shippingProfile.id,
          }

          await api
            .post("/admin/products", payload, adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          const response = await api
            .get("/admin/products?is_giftcard=false", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.data.products).toHaveLength(3)
          expect(response.data.products).toEqual(
            expect.not.arrayContaining([
              expect.objectContaining({ is_giftcard: true }),
            ])
          )
        })
        it("returns a list of products with child entities", async () => {
          const response = await api
            .get("/admin/products?order=created_at", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.data.products).toHaveLength(3)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: baseProduct.id,
                options: expect.arrayContaining([
                  expect.objectContaining({
                    id: expect.stringMatching(/^opt_*/),
                    created_at: expect.any(String),
                    updated_at: expect.any(String),
                  }),
                ]),
                images: expect.arrayContaining([
                  expect.objectContaining({
                    id: expect.stringMatching(/^img_*/),
                    created_at: expect.any(String),
                    updated_at: expect.any(String),
                  }),
                ]),
                variants: expect.arrayContaining([
                  expect.objectContaining({
                    id: baseProduct.variants[0].id,
                    created_at: expect.any(String),
                    updated_at: expect.any(String),
                    product_id: expect.stringMatching(/^prod_*/),
                    prices: expect.arrayContaining([
                      expect.objectContaining({
                        id: baseProduct.variants[0].prices[0].id,
                        variant_id: expect.stringMatching(/^variant_*/),
                        created_at: expect.any(String),
                        updated_at: expect.any(String),
                      }),
                    ]),
                    options: expect.arrayContaining([
                      expect.objectContaining({
                        id: expect.stringMatching(/^optval_*/),
                        value: "large",
                      }),
                    ]),
                  }),
                ]),
                tags: expect.arrayContaining([
                  expect.objectContaining({
                    id: expect.stringMatching(/^ptag_*/),
                    created_at: expect.any(String),
                    updated_at: expect.any(String),
                  }),
                ]),
                type: expect.objectContaining({
                  id: expect.stringMatching(/^ptyp_*/),
                  created_at: expect.any(String),
                  updated_at: expect.any(String),
                }),
                collection: expect.objectContaining({
                  id: expect.stringMatching(/^pcol_*/),
                  created_at: expect.any(String),
                  updated_at: expect.any(String),
                }),
                // // profile_id: expect.stringMatching(/^sp_*/),
                created_at: expect.any(String),
                updated_at: expect.any(String),
              }),
              expect.objectContaining({
                id: proposedProduct.id,
                created_at: expect.any(String),
                variants: expect.arrayContaining([
                  expect.objectContaining({
                    id: proposedProduct.variants[0].id,
                    created_at: expect.any(String),
                    updated_at: expect.any(String),
                    product_id: expect.stringMatching(/^prod_*/),
                    options: expect.arrayContaining([
                      expect.objectContaining({
                        id: expect.stringMatching(/^optval_*/),
                        value: "green",
                      }),
                    ]),
                  }),
                ]),
                tags: expect.arrayContaining([
                  expect.objectContaining({
                    id: expect.stringMatching(/^ptag*/),
                    created_at: expect.any(String),
                    updated_at: expect.any(String),
                  }),
                ]),
                type: expect.objectContaining({
                  id: expect.stringMatching(/^ptyp-*/),
                  created_at: expect.any(String),
                  updated_at: expect.any(String),
                }),
                collection: null,
                // profile_id: expect.stringMatching(/^sp_*/),
                updated_at: expect.any(String),
              }),
              expect.objectContaining({
                id: publishedProduct.id,
                // profile_id: expect.stringMatching(/^sp_*/),
                created_at: expect.any(String),
                type: expect.any(Object),
                collection: expect.any(Object),
                options: expect.any(Array),
                tags: expect.any(Array),
                variants: expect.any(Array),
                updated_at: expect.any(String),
              }),
            ])
          )
        })
        it("should return products filtered by price_list_id", async () => {
          const priceList = (
            await api.post(
              "/admin/price-lists",
              getPricelistFixture({
                title: "Test price list",
                prices: [
                  {
                    amount: 5000,
                    currency_code: "usd",
                    variant_id: baseProduct.variants[0].id,
                  },
                ],
              }),
              adminHeaders
            )
          ).data.price_list

          const res = await api.get(
            `/admin/products?price_list_id[]=${priceList.id}`,
            adminHeaders
          )

          expect(res.status).toEqual(200)
          expect(res.data.count).toEqual(1)
          expect(res.data.products).toEqual([
            expect.objectContaining({
              id: baseProduct.id,
            }),
          ])
        })
        it("should return products filtered by sales_channel_id", async () => {
          const salesChannel = (
            await api.post(
              "/admin/sales-channels",
              {
                name: "Sales",
              },
              adminHeaders
            )
          ).data.sales_channel

          const newProduct = (
            await api.post(
              "/admin/products",
              getProductFixture({
                title: "Test saleschannel",
                sales_channels: [{ id: salesChannel.id }],
                shipping_profile_id: shippingProfile.id,
              }),
              adminHeaders
            )
          ).data.product

          const res = await api.get(
            `/admin/products?sales_channel_id[]=${salesChannel.id}`,
            adminHeaders
          )

          expect(res.status).toEqual(200)
          expect(res.data.count).toEqual(1)
          expect(res.data.products).toEqual([
            expect.objectContaining({
              id: newProduct.id,
            }),
          ])
        })
        it("should return products filtered by external_id", async () => {
          const newProduct = (
            await api.post(
              "/admin/products",
              getProductFixture({
                title: "Test saleschannel",
                external_id: "test-external-id",
                shipping_profile_id: shippingProfile.id,
              }),
              adminHeaders
            )
          ).data.product

          const res = await api.get(
            `/admin/products?external_id[]=test-external-id`,
            adminHeaders
          )

          expect(res.status).toEqual(200)
          expect(res.data.products.length).toEqual(1)
          expect(res.data.products).toEqual([
            expect.objectContaining({
              id: newProduct.id,
            }),
          ])
        })
        it("returns a list of products filtered by variants[sku]", async () => {
          const productWithSku = await api.post(
            "/admin/products",
            getProductFixture({
              title: "Product with SKU",
              shipping_profile_id: shippingProfile.id,
              variants: [
                {
                  title: "Test variant",
                  sku: "SKU1234567890123",
                  prices: [{ currency_code: "usd", amount: 100 }],
                  options: {
                    size: "large",
                    color: "green",
                  },
                },
              ],
            }),
            adminHeaders
          )

          await api.post(
            "/admin/products",
            getProductFixture({
              title: "Product with different SKU",
              shipping_profile_id: shippingProfile.id,
              variants: [
                {
                  title: "Test variant 2",
                  sku: "SKU9876543210987",
                  prices: [{ currency_code: "usd", amount: 150 }],
                  options: {
                    size: "large",
                    color: "green",
                  },
                },
              ],
            }),
            adminHeaders
          )

          const response = await api
            .get("/admin/products?variants[sku]=SKU1234567890123", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(1)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: productWithSku.data.product.id,
                title: "Product with SKU",
                variants: expect.arrayContaining([
                  expect.objectContaining({
                    sku: "SKU1234567890123",
                  }),
                ]),
              }),
            ])
          )
        })
        it("returns a list of products filtered by variants[ean]", async () => {
          const productWithEan = await api.post(
            "/admin/products",
            getProductFixture({
              title: "Product with EAN",
              shipping_profile_id: shippingProfile.id,
              variants: [
                {
                  title: "Test variant",
                  ean: "1234567890123",
                  prices: [{ currency_code: "usd", amount: 100 }],
                  options: {
                    size: "large",
                    color: "green",
                  },
                },
              ],
            }),
            adminHeaders
          )

          await api.post(
            "/admin/products",
            getProductFixture({
              title: "Product with different EAN",
              shipping_profile_id: shippingProfile.id,
              variants: [
                {
                  title: "Test variant 2",
                  ean: "9876543210987",
                  prices: [{ currency_code: "usd", amount: 150 }],
                  options: {
                    size: "large",
                    color: "green",
                  },
                },
              ],
            }),
            adminHeaders
          )

          const response = await api
            .get("/admin/products?variants[ean]=1234567890123", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(1)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: productWithEan.data.product.id,
                title: "Product with EAN",
                variants: expect.arrayContaining([
                  expect.objectContaining({
                    ean: "1234567890123",
                  }),
                ]),
              }),
            ])
          )
        })
        it("returns a list of products filtered by variants[upc]", async () => {
          const productWithUpc = await api.post(
            "/admin/products",
            getProductFixture({
              title: "Product with UPC",
              shipping_profile_id: shippingProfile.id,
              variants: [
                {
                  title: "Test variant",
                  upc: "123456789012",
                  prices: [{ currency_code: "usd", amount: 200 }],
                  options: {
                    size: "large",
                    color: "green",
                  },
                },
              ],
            }),
            adminHeaders
          )

          await api.post(
            "/admin/products",
            getProductFixture({
              title: "Product with different UPC",
              shipping_profile_id: shippingProfile.id,
              variants: [
                {
                  title: "Test variant 2",
                  upc: "098765432109",
                  prices: [{ currency_code: "usd", amount: 250 }],
                  options: {
                    size: "large",
                    color: "green",
                  },
                },
              ],
            }),
            adminHeaders
          )

          const response = await api
            .get("/admin/products?variants[upc]=123456789012", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(1)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: productWithUpc.data.product.id,
                title: "Product with UPC",
                variants: expect.arrayContaining([
                  expect.objectContaining({
                    upc: "123456789012",
                  }),
                ]),
              }),
            ])
          )
        })
        it("returns a list of products filtered by variants[barcode]", async () => {
          const productWithBarcode = await api.post(
            "/admin/products",
            getProductFixture({
              title: "Product with Barcode",
              shipping_profile_id: shippingProfile.id,
              variants: [
                {
                  title: "Test variant",
                  barcode: "1234567890",
                  prices: [{ currency_code: "usd", amount: 300 }],
                  options: {
                    size: "large",
                    color: "green",
                  },
                },
              ],
            }),
            adminHeaders
          )

          await api.post(
            "/admin/products",
            getProductFixture({
              title: "Product with different Barcode",
              shipping_profile_id: shippingProfile.id,
              variants: [
                {
                  title: "Test variant 2",
                  barcode: "0987654321",
                  prices: [{ currency_code: "usd", amount: 350 }],
                  options: {
                    size: "large",
                    color: "green",
                  },
                },
              ],
            }),
            adminHeaders
          )

          const response = await api
            .get("/admin/products?variants[barcode]=1234567890", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(1)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: productWithBarcode.data.product.id,
                title: "Product with Barcode",
                variants: expect.arrayContaining([
                  expect.objectContaining({
                    barcode: "1234567890",
                  }),
                ]),
              }),
            ])
          )
        })
        it("returns empty list when filtering by non-existent variants[ean]", async () => {
          const response = await api
            .get("/admin/products?variants[ean]=5555555555555", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(0)
        })
        it("returns empty list when filtering by non-existent variants[upc]", async () => {
          const response = await api
            .get("/admin/products?variants[upc]=555555555555", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(0)
        })
        it("returns empty list when filtering by non-existent variants[barcode]", async () => {
          const response = await api
            .get("/admin/products?variants[barcode]=5555555555", adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.products).toHaveLength(0)
        })
        it("should get product variants filtered by sku", async () => {
          const payload = {
            title: "Test product - 1",
            handle: "test-1",
            options: [{ title: "size", values: ["x", "l"] }],
            shipping_profile_id: shippingProfile.id,
            variants: [
              {
                title: "Custom inventory 1",
                prices: [{ currency_code: "usd", amount: 100 }],
                options: { size: "x" },
                sku: "sku-123",
              },
              {
                title: "Custom inventory 2",
                prices: [{ currency_code: "usd", amount: 100 }],
                options: { size: "l" },
                sku: "sku-456",
              },
            ],
          }

          const product = (
            await api.post(`/admin/products`, payload, adminHeaders)
          ).data.product

          const variants = (
            await api.get(
              `/admin/products/${product.id}/variants?sku=sku-123`,
              adminHeaders
            )
          ).data.variants

          expect(variants).toEqual([
            expect.objectContaining({
              title: "Custom inventory 1",
              product_id: product.id,
            }),
          ])
        })
        it("should get product variants filtered by manage_inventory", async () => {
          const payload = {
            title: "Test product - 1",
            handle: "test-1",
            options: [{ title: "size", values: ["x", "l"] }],
            shipping_profile_id: shippingProfile.id,
            variants: [
              {
                title: "Custom inventory 1",
                prices: [{ currency_code: "usd", amount: 100 }],
                manage_inventory: true,
                options: { size: "x" },
                inventory_items: [],
              },
              {
                title: "Custom inventory 2",
                prices: [{ currency_code: "usd", amount: 100 }],
                options: { size: "l" },
                manage_inventory: false,
              },
            ],
          }

          const product = (
            await api.post(`/admin/products`, payload, adminHeaders)
          ).data.product

          let variants = (
            await api.get(
              `/admin/products/${product.id}/variants?manage_inventory=true`,
              adminHeaders
            )
          ).data.variants

          expect(variants).toEqual([
            expect.objectContaining({
              title: "Custom inventory 1",
              product_id: product.id,
            }),
          ])

          variants = (
            await api.get(
              `/admin/products/${product.id}/variants?manage_inventory=false`,
              adminHeaders
            )
          ).data.variants

          expect(variants).toEqual([
            expect.objectContaining({
              title: "Custom inventory 2",
              product_id: product.id,
            }),
          ])
        })
}
