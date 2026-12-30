import {it} from "node:test"
import {expect} from "expect"
import qs from "qs"

const PriceListStatus = {ACTIVE:"active"}
const PriceListType = {SALE:"sale", OVERRIDE:"override"}
const ProductStatus = {PUBLISHED: "published"}

export function cases({api,region,customerGroup,storeHeadersWithCustomer,adminHeaders,storeHeaders,publishableKey,salesChannel1,salesChannel2,
  publishableKey1,defaultSalesChannel,linkedProduct,unlinkedProduct,product,product1,product2,product3,
  collection,shippingProfile,createProducts,createCategory,createSalesChannel,getOptionValueId}) {
      it("should return 404 when the requested product doesn't exist", async () => {
        await api.post(
          `/admin/api-keys/${publishableKey.id}/sales-channels`,
          {
            add: [salesChannel1.id],
          },
          adminHeaders
        )

        const response = await api
          .get(`/store/products/does-not-exist`, {
            headers: {
              ...adminHeaders.headers,
              "x-publishable-api-key": publishableKey.token,
            },
          })
          .catch((err) => {
            return err.response
          })

        expect(response.status).toEqual(404)
        expect(response.data.message).toEqual(
          "Product with id: does-not-exist was not found"
        )
      })
      it("should not list published products that aren't in the publishable key's sales channel", async () => {
        const { count } = (
          await api.get("/admin/sales-channels", adminHeaders)
        ).data
        expect(count).toEqual(1)

        const response = await api.get(`/store/products`, {
          headers: {
            ...adminHeaders.headers,
            "x-publishable-api-key": publishableKey.token,
          },
        })

        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({ id: linkedProduct.id }),
        ])

        const err = await api
          .get(`/store/products/${unlinkedProduct.id}`, {
            headers: {
              ...adminHeaders.headers,
              "x-publishable-api-key": publishableKey.token,
            },
          })
          .catch((e) => e)

        expect(err.response.status).toEqual(404)
      })
      it("should list all published products", async () => {
        let response = await api.get(`/store/products`, storeHeaders)

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(3)
        expect(response.data.products).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: product.id,
            }),
            expect.objectContaining({
              id: product2.id,
            }),
            expect.objectContaining({
              id: product3.id,
            }),
          ])
        )

        response = await api.get(`/store/products?q=uniquely`, storeHeaders)

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({
            id: product2.id,
          }),
        ])
      })
      it("should list all products with images ordered by rank", async () => {
        const response = await api.get("/store/products", storeHeaders)

        expect(response.data.products).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: product.id,
              images: expect.arrayContaining([
                expect.objectContaining({ url: "image-one", rank: 0 }),
                expect.objectContaining({ url: "image-two", rank: 1 }),
              ]),
            }),
          ])
        )
      })
      it("should list all products excluding variants", async () => {
        let response = await api.get(
          `/admin/products?fields=-variants`,
          adminHeaders
        )

        expect(response.data.count).toEqual(4)

        for (let product of response.data.products) {
          expect(product.variants).toBeUndefined()
        }
      })
      it("should list all products for a sales channel", async () => {
        const salesChannel = await createSalesChannel(
          { name: "sales channel test" },
          [product.id]
        )

        await api.post(
          `/admin/api-keys/${publishableKey.id}/sales-channels`,
          { add: [salesChannel.id] },
          adminHeaders
        )

        let response = await api.get(
          `/store/products?sales_channel_id[]=${salesChannel.id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({
            id: product.id,
          }),
        ])
      })
      it("should list all products for a category", async () => {
        const category = await createCategory(
          { name: "test", is_internal: false, is_active: true },
          [product.id]
        )

        const category2 = await createCategory(
          { name: "test2", is_internal: true, is_active: true },
          [product2.id]
        )

        const response = await api.get(
          `/store/products?category_id[]=${category.id}&category_id[]=${category2.id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({
            id: product.id,
          }),
        ])
      })
      it("should list all products for a category using $and filters", async () => {
        const category = await createCategory(
          { name: "test", is_internal: false, is_active: true },
          [product.id]
        )

        const category2 = await createCategory(
          { name: "test2", is_internal: true, is_active: true },
          [product2.id]
        )

        const searchParam = qs.stringify({
          $and: [{ category_id: [category.id, category2.id] }],
        })

        const response = await api.get(
          `/store/products?${searchParam}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({
            id: product.id,
          }),
        ])
      })
      it("should not list published products of an internal category", async () => {
        const category = await createCategory(
          { name: "internal", is_internal: true, is_active: true },
          [product2.id]
        )

        const response = await api.get(
          `/store/products?category_id[]=${category.id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(0)
        expect(response.data.products).toEqual([])
      })
      it("should not list published products of an inactive category", async () => {
        const category = await createCategory(
          { name: "inactive", is_internal: false, is_active: false },
          [product2.id]
        )

        const response = await api.get(
          `/store/products?category_id[]=${category.id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(0)
        expect(response.data.products).toEqual([])
      })
      it("should not return internal categories of listed products", async () => {
        const internalCategory = await createCategory(
          { name: "internal", is_internal: true, is_active: true },
          [product2.id]
        )
        const publicCategory = await createCategory(
          { name: "public", is_internal: false, is_active: true },
          [product2.id]
        )

        const response = await api.get(
          `/store/products?id=${product2.id}&fields=id,*categories`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        const categoryIds = response.data.products[0].categories.map(
          (category) => category.id
        )
        expect(categoryIds).toEqual([publicCategory.id])
        expect(categoryIds).not.toContain(internalCategory.id)
      })
      it("should not return the internal parent of a listed product's category", async () => {
        const internalParent = await createCategory(
          { name: "internal parent", is_internal: true, is_active: true },
          [product2.id]
        )
        const publicChild = await createCategory(
          {
            name: "public child",
            is_internal: false,
            is_active: true,
            parent_category_id: internalParent.id,
          },
          [product2.id]
        )

        const response = await api.get(
          `/store/products?id=${product2.id}&fields=id,*categories`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        const categories = response.data.products[0].categories
        expect(categories.map((category) => category.id)).toEqual([
          publicChild.id,
        ])
        expect(categories[0].parent_category).toBeFalsy()
      })
      it("should keep the public parent of a listed product's category", async () => {
        const publicParent = await createCategory(
          { name: "public parent", is_internal: false, is_active: true },
          []
        )
        await createCategory(
          {
            name: "public child",
            is_internal: false,
            is_active: true,
            parent_category_id: publicParent.id,
          },
          [product2.id]
        )

        const response = await api.get(
          `/store/products?id=${product2.id}&fields=id,*categories`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.products[0].categories[0].parent_category).toEqual(
          expect.objectContaining({ id: publicParent.id })
        )
      })
      it("returns a list of ordered products by id ASC", async () => {
        const response = await api.get("/store/products?order=id", storeHeaders)
        expect(response.status).toEqual(200)
        expect(response.data.products).toEqual(
          [product.id, product2.id, product3.id]
            .sort((p1, p2) => p1.localeCompare(p2))
            .map((id) => expect.objectContaining({ id }))
        )
      })
      it("returns a list of ordered products by id DESC", async () => {
        const response = await api.get(
          "/store/products?order=-id",
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.products).toEqual(
          [product.id, product2.id, product3.id]
            .sort((p1, p2) => p2.localeCompare(p1))
            .map((id) => expect.objectContaining({ id }))
        )
      })
      it("returns a list of ordered products by variant title ASC", async () => {
        const response = await api.get(
          "/store/products?order=variants.title",
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.products.map((p) => p.id)).toEqual([
          product.id,
          product2.id,
          product3.id,
        ])
      })
      it("returns a list of ordered products by variant title DESC", async () => {
        const response = await api.get(
          "/store/products?order=-variants.title",
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.products.map((p) => p.id)).toEqual([
          product3.id,
          product2.id,
          product.id,
        ])
      })
      it("products contain only fields defined with `fields` param", async () => {
        const response = await api.get(
          "/store/products?fields=handle",
          storeHeaders
        )
        expect(response.status).toEqual(200)
        expect(Object.keys(response.data.products[0])).toEqual(["handle", "id"])
      })
      it("returns a list of products in collection", async () => {
        const response = await api.get(
          `/store/products?collection_id[]=${collection.id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({ id: product.id }),
        ])
      })
      it("returns a list of products with a given tag", async () => {
        const response = await api.get(
          `/store/products?tag_id[]=${product.tags[0].id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({ id: product.id }),
        ])
      })
      it("returns the external_id field when requested with `fields` param", async () => {
        const response = await api.get(
          "/store/products/" + product.id,
          storeHeaders
        )
        expect(response.status).toEqual(200)
        expect(response.data.product.external_id).toBeUndefined()

        const response2 = await api.get(
          "/store/products/" + product.id + "?fields=+external_id",
          storeHeaders
        )
        expect(response2.status).toEqual(200)
        expect(response2.data.product.external_id).toEqual(product.external_id)
      })
      it("returns a list of products with given external_id", async () => {
        const response2 = await api.get(
          "/store/products/" + product.id + "?fields=+external_id",
          storeHeaders
        )
        expect(response2.status).toEqual(200)
        expect(response2.data.product.external_id).toBeTruthy()
        expect(response2.data.product.external_id).toEqual(product.external_id)

        const response = await api.get(
          `/store/products?external_id[]=${product.external_id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({ id: product.id }),
        ])
      })
      it("can filter products by ean", async () => {
        const response = await api.get(
          `/store/products?variants[ean]=${product.variants[0].ean}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({ id: product.id }),
        ])
      })
      it("can filter products by upc", async () => {
        const response = await api.get(
          `/store/products?variants[upc]=${product.variants[0].upc}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({ id: product.id }),
        ])
      })
      it("can filter products by barcode", async () => {
        const response = await api.get(
          `/store/products?variants[barcode]=${product.variants[0].barcode}`,
          storeHeaders
        )
        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({ id: product.id }),
        ])
      })
      it("can filter products by sku", async () => {
        const response = await api.get(
          `/store/products?variants[sku]=${product.variants[0].sku}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({ id: product.id }),
        ])
      })
      it("returns a list of products with one of the given handles", async () => {
        const response = await api.get(
          `/store/products?handle[]=${product.handle}&handle[]=${product2.handle}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(2)
        expect(response.data.products).toEqual([
          expect.objectContaining({ id: product.id }),
          expect.objectContaining({ id: product2.id }),
        ])
      })
      it("returns a list of products with one of the given titles", async () => {
        const response = await api.get(
          `/store/products?title[]=${product.title}&title[]=${product2.title}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(2)
        expect(response.data.products).toEqual([
          expect.objectContaining({ id: product.id }),
          expect.objectContaining({ id: product2.id }),
        ])
      })
      it("returns a list of products in with a given handle", async () => {
        const response = await api.get(
          `/store/products?handle=${product.handle}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({ id: product.id }),
        ])
      })
      it("returns a list of products filtered by variant options", async () => {
        const option = product.options.find((o) => o.title === "size")
        const response = await api.get(
          `/store/products?variants.options[option_id]=${option?.id}&variants.options[value]=large`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({ id: product.id }),
        ])
      })
      it("should return the options and option values of a product in their ranked order", async () => {
        const size = product.options.find((o) => o.title === "size")

        await api.post(
          `/admin/products/${product.id}/options/batch`,
          {
            update: [
              { product_option_id: size.id, ranks: { small: 0, large: 1 } },
            ],
            ranks: { color: 0, size: 1 },
          },
          adminHeaders
        )

        const response = await api.get(
          `/store/products?id=${product.id}&fields=options.title,options.values.value,options.values.rank`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.products[0].options).toEqual([
          expect.objectContaining({
            title: "color",
            values: [expect.objectContaining({ value: "green", rank: 0 })],
          }),
          expect.objectContaining({
            title: "size",
            values: [
              expect.objectContaining({ value: "small", rank: 0 }),
              expect.objectContaining({ value: "large", rank: 1 }),
            ],
          }),
        ])
      })
      it("should return a list of products filtered by option value ids", async () => {
        const sizeLargeId = getOptionValueId(product, "size", "large")
        expect(sizeLargeId).toBeDefined()

        const response = await api.get(
          `/store/products?option_value_id[]=${sizeLargeId}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({ id: product.id }),
        ])
      })
      it("should return products that have at least one variant with the given option value combinations", async () => {
        const sizeLargeId = getOptionValueId(product, "size", "large")
        const sizeSmallId = getOptionValueId(product, "size", "small")
        const colorGreenId = getOptionValueId(product, "color", "green")
        expect(sizeLargeId).toBeDefined()
        expect(sizeSmallId).toBeDefined()
        expect(colorGreenId).toBeDefined()

        const query = qs.stringify(
          { option_value_id: [sizeLargeId, sizeSmallId, colorGreenId] },
          { arrayFormat: "repeat" }
        )

        const response = await api.get(`/store/products?${query}`, storeHeaders)

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.products).toEqual([
          expect.objectContaining({ id: product.id }),
        ])
      })
      it("should exclude products that don't have variant with the given option value combinations", async () => {
        const sizeLargeId = getOptionValueId(product, "size", "large")
        const materialCottonId = getOptionValueId(
          product2,
          "material",
          "cotton"
        )
        expect(sizeLargeId).toBeDefined()
        expect(materialCottonId).toBeDefined()

        const query = qs.stringify(
          { option_value_id: [sizeLargeId, materialCottonId] },
          { arrayFormat: "repeat" }
        )

        const response = await api.get(`/store/products?${query}`, storeHeaders)

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(0)
        expect(response.data.products).toEqual([])
      })
        it("should list all products for a sales channel", async () => {
          let response = await api.get(
            `/store/products?sales_channel_id[]=${salesChannel1.id}`,
            { headers: { "x-publishable-api-key": publishableKey1.token } }
          )

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(1)
          expect(response.data.products).toEqual([
            expect.objectContaining({
              id: product.id,
            }),
          ])
        })
        it("should list products by id", async () => {
          let response = await api.get(
            `/store/products?id[]=${product.id}`,
            storeHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(1)
          expect(response.data.products).toEqual([
            expect.objectContaining({
              id: product.id,
            }),
          ])
        })
        it("should throw error when publishable key is invalid", async () => {
          let error = await api
            .get(`/store/products?sales_channel_id[]=does-not-exist`, {
              headers: { "x-publishable-api-key": "does-not-exist" },
            })
            .catch((e) => e)

          expect(error.response.status).toEqual(400)
          expect(error.response.data).toEqual({
            message: `A valid publishable key is required to proceed with the request`,
            type: "not_allowed",
          })
        })
      it("should throw error when calculating prices without context", async () => {
        let error = await api
          .get(
            `/store/products?fields=*variants.calculated_price`,
            storeHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
        expect(error.response.data).toEqual({
          message:
            "Missing required pricing context to calculate prices - region_id",
          type: "invalid_data",
        })
      })
      it("should list products with prices when context is present", async () => {
        let response = await api.get(
          `/store/products?fields=*variants.calculated_price&region_id=${region.id}`,
          storeHeaders
        )

        const expectation = expect.arrayContaining([
          expect.objectContaining({
            id: product.id,
            variants: [
              expect.objectContaining({
                calculated_price: {
                  id: expect.any(String),
                  is_calculated_price_price_list: false,
                  is_calculated_price_tax_inclusive: false,
                  calculated_amount: 3000,
                  raw_calculated_amount: {
                    value: "3000",
                    precision: 20,
                  },
                  is_original_price_price_list: false,
                  is_original_price_tax_inclusive: false,
                  original_amount: 3000,
                  raw_original_amount: {
                    value: "3000",
                    precision: 20,
                  },
                  currency_code: "usd",
                  calculated_price: {
                    id: expect.any(String),
                    price_list_id: null,
                    price_list_type: null,
                    min_quantity: null,
                    max_quantity: null,
                  },
                  original_price: {
                    id: expect.any(String),
                    price_list_id: null,
                    price_list_type: null,
                    min_quantity: null,
                    max_quantity: null,
                  },
                },
              }),
            ],
          }),
        ])

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(3)
        expect(response.data.products).toEqual(expectation)

        // with only region_id
        response = await api.get(
          `/store/products?region_id=${region.id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.products).toEqual(expectation)
      })
        it("should list products with prices with a sale price list price", async () => {
          const priceList = (
            await api.post(
              `/admin/price-lists`,
              {
                title: "test price list",
                description: "test",
                status: PriceListStatus.ACTIVE,
                type: PriceListType.SALE,
                prices: [
                  {
                    amount: 350,
                    currency_code: "usd",
                    variant_id: product.variants[0].id,
                  },
                ],
                rules: { "customer.groups.id": [customerGroup.id] },
              },
              adminHeaders
            )
          ).data.price_list

          let response = await api.get(
            `/store/products?fields=*variants.calculated_price&region_id=${region.id}`,
            storeHeadersWithCustomer
          )

          const expectation = expect.arrayContaining([
            expect.objectContaining({
              id: product.id,
              variants: [
                expect.objectContaining({
                  calculated_price: {
                    id: expect.any(String),
                    is_calculated_price_price_list: true,
                    is_calculated_price_tax_inclusive: false,
                    calculated_amount: 350,
                    raw_calculated_amount: {
                      value: "350",
                      precision: 20,
                    },
                    is_original_price_price_list: false,
                    is_original_price_tax_inclusive: false,
                    original_amount: 3000,
                    raw_original_amount: {
                      value: "3000",
                      precision: 20,
                    },
                    currency_code: "usd",
                    calculated_price: {
                      id: expect.any(String),
                      price_list_id: priceList.id,
                      price_list_type: "sale",
                      min_quantity: null,
                      max_quantity: null,
                    },
                    original_price: {
                      id: expect.any(String),
                      price_list_id: null,
                      price_list_type: null,
                      min_quantity: null,
                      max_quantity: null,
                    },
                  },
                }),
              ],
            }),
          ])

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(3)
          expect(response.data.products).toEqual(expectation)

          // with only region_id
          response = await api.get(
            `/store/products?region_id=${region.id}`,
            storeHeadersWithCustomer
          )

          expect(response.status).toEqual(200)
          expect(response.data.products).toEqual(expectation)
        })
        it("should list products with prices with a default price when the price list price is higher and the price list is of type SALE", async () => {
          const priceList = (
            await api.post(
              `/admin/price-lists`,
              {
                title: "test price list",
                description: "test",
                status: PriceListStatus.ACTIVE,
                type: PriceListType.SALE,
                prices: [
                  {
                    amount: 3500,
                    currency_code: "usd",
                    variant_id: product.variants[0].id,
                  },
                ],
                rules: { "customer.groups.id": [customerGroup.id] },
              },
              adminHeaders
            )
          ).data.price_list

          let response = await api.get(
            `/store/products?fields=*variants.calculated_price&region_id=${region.id}`,
            storeHeadersWithCustomer
          )

          const expectation = expect.arrayContaining([
            expect.objectContaining({
              id: product.id,
              variants: [
                expect.objectContaining({
                  calculated_price: {
                    id: expect.any(String),
                    is_calculated_price_price_list: false,
                    is_calculated_price_tax_inclusive: false,
                    calculated_amount: 3000,
                    raw_calculated_amount: {
                      value: "3000",
                      precision: 20,
                    },
                    is_original_price_price_list: false,
                    is_original_price_tax_inclusive: false,
                    original_amount: 3000,
                    raw_original_amount: {
                      value: "3000",
                      precision: 20,
                    },
                    currency_code: "usd",
                    calculated_price: {
                      id: expect.any(String),
                      price_list_id: null,
                      price_list_type: null,
                      min_quantity: null,
                      max_quantity: null,
                    },
                    original_price: {
                      id: expect.any(String),
                      price_list_id: null,
                      price_list_type: null,
                      min_quantity: null,
                      max_quantity: null,
                    },
                  },
                }),
              ],
            }),
          ])

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(3)
          expect(response.data.products).toEqual(expectation)

          // with only region_id
          response = await api.get(
            `/store/products?region_id=${region.id}`,
            storeHeadersWithCustomer
          )

          expect(response.status).toEqual(200)
          expect(response.data.products).toEqual(expectation)
        })
        it("should list products with prices with a override price list price", async () => {
          const priceList = (
            await api.post(
              `/admin/price-lists`,
              {
                title: "test price list",
                description: "test",
                status: PriceListStatus.ACTIVE,
                type: PriceListType.OVERRIDE,
                prices: [
                  {
                    amount: 350,
                    currency_code: "usd",
                    variant_id: product.variants[0].id,
                  },
                ],
                rules: { "customer.groups.id": [customerGroup.id] },
              },
              adminHeaders
            )
          ).data.price_list

          let response = await api.get(
            `/store/products?fields=*variants.calculated_price&region_id=${region.id}`,
            storeHeadersWithCustomer
          )

          const expectation = expect.arrayContaining([
            expect.objectContaining({
              id: product.id,
              variants: [
                expect.objectContaining({
                  calculated_price: {
                    id: expect.any(String),
                    is_calculated_price_price_list: true,
                    is_calculated_price_tax_inclusive: false,
                    calculated_amount: 350,
                    raw_calculated_amount: {
                      value: "350",
                      precision: 20,
                    },
                    is_original_price_price_list: true,
                    is_original_price_tax_inclusive: false,
                    original_amount: 350,
                    raw_original_amount: {
                      value: "350",
                      precision: 20,
                    },
                    currency_code: "usd",
                    calculated_price: {
                      id: expect.any(String),
                      price_list_id: priceList.id,
                      price_list_type: "override",
                      min_quantity: null,
                      max_quantity: null,
                    },
                    original_price: {
                      id: expect.any(String),
                      price_list_id: priceList.id,
                      price_list_type: "override",
                      min_quantity: null,
                      max_quantity: null,
                    },
                  },
                }),
              ],
            }),
          ])

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(3)
          expect(response.data.products).toEqual(expectation)

          // with only region_id
          response = await api.get(
            `/store/products?region_id=${region.id}`,
            storeHeadersWithCustomer
          )

          expect(response.status).toEqual(200)
          expect(response.data.products).toEqual(expectation)
        })
        it("should list products with prices with a override price list price even if the price list price is higher than the default price", async () => {
          const priceList = (
            await api.post(
              `/admin/price-lists`,
              {
                title: "test price list",
                description: "test",
                status: PriceListStatus.ACTIVE,
                type: PriceListType.OVERRIDE,
                prices: [
                  {
                    amount: 35000,
                    currency_code: "usd",
                    variant_id: product.variants[0].id,
                  },
                ],
                rules: { "customer.groups.id": [customerGroup.id] },
              },
              adminHeaders
            )
          ).data.price_list

          let response = await api.get(
            `/store/products?fields=*variants.calculated_price&region_id=${region.id}`,
            storeHeadersWithCustomer
          )

          const expectation = expect.arrayContaining([
            expect.objectContaining({
              id: product.id,
              variants: [
                expect.objectContaining({
                  calculated_price: {
                    id: expect.any(String),
                    is_calculated_price_price_list: true,
                    is_calculated_price_tax_inclusive: false,
                    calculated_amount: 35000,
                    raw_calculated_amount: {
                      value: "35000",
                      precision: 20,
                    },
                    is_original_price_price_list: true,
                    is_original_price_tax_inclusive: false,
                    original_amount: 35000,
                    raw_original_amount: {
                      value: "35000",
                      precision: 20,
                    },
                    currency_code: "usd",
                    calculated_price: {
                      id: expect.any(String),
                      price_list_id: priceList.id,
                      price_list_type: "override",
                      min_quantity: null,
                      max_quantity: null,
                    },
                    original_price: {
                      id: expect.any(String),
                      price_list_id: priceList.id,
                      price_list_type: "override",
                      min_quantity: null,
                      max_quantity: null,
                    },
                  },
                }),
              ],
            }),
          ])

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(3)
          expect(response.data.products).toEqual(expectation)

          // with only region_id
          response = await api.get(
            `/store/products?region_id=${region.id}`,
            storeHeadersWithCustomer
          )

          expect(response.status).toEqual(200)
          expect(response.data.products).toEqual(expectation)
        })
      it("should return 404 for a product outside the only sales channel", async () => {
        const salesChannels = (
          await api.get("/admin/sales-channels", adminHeaders)
        ).data.sales_channels

        for (const { id } of salesChannels) {
          if (id !== defaultSalesChannel.id) {
            await api.delete(`/admin/sales-channels/${id}`, adminHeaders)
          }
        }

        expect(
          (await api.get("/admin/sales-channels", adminHeaders)).data.count
        ).toEqual(1)

        const [unlinkedProduct] = await createProducts({
          title: "unlinked product",
          status: ProductStatus.PUBLISHED,
          shipping_profile_id: shippingProfile.id,
          options: [{ title: "size", values: ["large"] }],
          variants: [
            {
              title: "unlinked variant",
              options: { size: "large" },
              prices: [{ amount: 3000, currency_code: "usd" }],
            },
          ],
        })

        const response = await api
          .get(`/store/products/${unlinkedProduct.id}`, storeHeaders)
          .catch((e) => e.response)

        expect(response.status).toEqual(404)
      })
      it("should retrieve product successfully", async () => {
        let response = await api.get(
          `/store/products/${product.id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.product).toEqual(
          expect.objectContaining({
            id: product.id,
            variants: [
              expect.objectContaining({
                id: expect.any(String),
              }),
            ],
          })
        )
      })
      it("should retrieve product with images ordered by rank", async () => {
        const response = await api.get(
          `/store/products/${product.id}`,
          storeHeaders
        )

        expect(response.data.product.images).toEqual(
          expect.arrayContaining([
            expect.objectContaining({ url: "image-one", rank: 0 }),
            expect.objectContaining({ url: "image-two", rank: 1 }),
          ])
        )
      })
      it("should retrieve product withhout category if the categories field is passed", async () => {
        const [product] = await createProducts({
          title: "test category prod",
          status: ProductStatus.PUBLISHED,
          options: [{ title: "size", values: ["large"] }],
          variants: [
            {
              title: "test category variant",
              options: { size: "large" },
              prices: [
                {
                  amount: 3000,
                  currency_code: "usd",
                },
              ],
            },
          ],
        })

        await api.post(
          `/admin/sales-channels/${defaultSalesChannel.id}/products`,
          { add: [product.id] },
          adminHeaders
        )

        const response = await api.get(
          `/store/products/${product.id}?fields=*categories`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.product).toEqual(
          expect.objectContaining({
            id: product.id,
            categories: [],
          })
        )
      })
      it("should retrieve product with category", async () => {
        const [product] = await createProducts({
          title: "test category prod",
          status: ProductStatus.PUBLISHED,
          options: [{ title: "size", values: ["large"] }],
          variants: [
            {
              title: "test category variant",
              options: { size: "large" },
              prices: [
                {
                  amount: 3000,
                  currency_code: "usd",
                },
              ],
            },
          ],
        })

        const category = await createCategory(
          { name: "test", is_internal: false, is_active: true },
          [product.id]
        )

        await api.post(
          `/admin/sales-channels/${defaultSalesChannel.id}/products`,
          { add: [product.id] },
          adminHeaders
        )

        const response = await api.get(
          `/store/products/${product.id}?fields=*categories`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.product).toEqual(
          expect.objectContaining({
            id: product.id,
            categories: [expect.objectContaining({ id: category.id })],
          })
        )
      })
      it("should return product without internal category", async () => {
        const [product] = await createProducts({
          title: "test category prod",
          status: ProductStatus.PUBLISHED,
          options: [{ title: "size", values: ["large"] }],
          variants: [
            {
              title: "test category variant",
              options: { size: "large" },
              prices: [
                {
                  amount: 3000,
                  currency_code: "usd",
                },
              ],
            },
          ],
        })

        const category = await createCategory(
          { name: "test", is_internal: true, is_active: true },
          [product.id]
        )

        await api.post(
          `/admin/sales-channels/${defaultSalesChannel.id}/products`,
          { add: [product.id] },
          adminHeaders
        )

        const response = await api.get(
          `/store/products/${product.id}?fields=*categories`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.product).toEqual(
          expect.objectContaining({
            id: product.id,
            categories: [],
          })
        )
      })
      it("should not return the internal parent of a product's category", async () => {
        const [product] = await createProducts({
          title: "test category prod",
          status: ProductStatus.PUBLISHED,
          options: [{ title: "size", values: ["large"] }],
          variants: [
            {
              title: "test category variant",
              options: { size: "large" },
              prices: [
                {
                  amount: 3000,
                  currency_code: "usd",
                },
              ],
            },
          ],
        })

        const internalParent = await createCategory(
          { name: "internal parent", is_internal: true, is_active: true },
          [product.id]
        )
        const publicChild = await createCategory(
          {
            name: "public child",
            is_internal: false,
            is_active: true,
            parent_category_id: internalParent.id,
          },
          [product.id]
        )

        await api.post(
          `/admin/sales-channels/${defaultSalesChannel.id}/products`,
          { add: [product.id] },
          adminHeaders
        )

        const response = await api.get(
          `/store/products/${product.id}?fields=*categories`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        const categories = response.data.product.categories
        expect(categories.map((category) => category.id)).toEqual([
          publicChild.id,
        ])
        expect(categories[0].parent_category).toBeFalsy()
      })
      it("should return product without internal category (multicategory example)", async () => {
        const [product] = await createProducts({
          title: "test category prod",
          status: ProductStatus.PUBLISHED,
          options: [{ title: "size", values: ["large"] }],
          variants: [
            {
              title: "test category variant",
              options: { size: "large" },
              prices: [
                {
                  amount: 3000,
                  currency_code: "usd",
                },
              ],
            },
          ],
        })

        const categoryInternal = await createCategory(
          { name: "test", is_internal: true, is_active: true },
          [product.id]
        )

        const categoryPublic = await createCategory(
          { name: "test_public", is_internal: false, is_active: true },
          [product.id]
        )

        await api.post(
          `/admin/sales-channels/${defaultSalesChannel.id}/products`,
          { add: [product.id] },
          adminHeaders
        )

        const response = await api.get(
          `/store/products/${product.id}?fields=*categories`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.product.categories.length).toEqual(1)

        expect(response.data.product).toEqual(
          expect.objectContaining({
            id: product.id,
            categories: [expect.objectContaining({ id: categoryPublic.id })],
          })
        )
      })
      it("should throw error when calculating prices without context", async () => {
        let error = await api
          .get(
            `/store/products/${product.id}?fields=*variants.calculated_price`,
            storeHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
        expect(error.response.data).toEqual({
          message:
            "Missing required pricing context to calculate prices - region_id",
          type: "invalid_data",
        })
      })
      it("should get product with prices when context is present", async () => {
        let response = await api.get(
          `/store/products/${product.id}?fields=*variants.calculated_price&region_id=${region.id}`,
          storeHeaders
        )

        const expectation = expect.objectContaining({
          id: product.id,
          variants: [
            expect.objectContaining({
              calculated_price: {
                id: expect.any(String),
                is_calculated_price_price_list: false,
                is_calculated_price_tax_inclusive: false,
                calculated_amount: 3000,
                raw_calculated_amount: {
                  value: "3000",
                  precision: 20,
                },
                is_original_price_price_list: false,
                is_original_price_tax_inclusive: false,
                original_amount: 3000,
                raw_original_amount: {
                  value: "3000",
                  precision: 20,
                },
                currency_code: "usd",
                calculated_price: {
                  id: expect.any(String),
                  price_list_id: null,
                  price_list_type: null,
                  min_quantity: null,
                  max_quantity: null,
                },
                original_price: {
                  id: expect.any(String),
                  price_list_id: null,
                  price_list_type: null,
                  min_quantity: null,
                  max_quantity: null,
                },
              },
            }),
          ],
        })

        expect(response.status).toEqual(200)
        expect(response.data.product).toEqual(expectation)

        // with only region_id
        response = await api.get(
          `/store/products/${product.id}?region_id=${region.id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.product).toEqual(expectation)
      })
        it("should return product with sale price list prices", async () => {
          const priceList = (
            await api.post(
              `/admin/price-lists`,
              {
                title: "test price list",
                description: "test",
                status: PriceListStatus.ACTIVE,
                type: PriceListType.SALE,
                prices: [
                  {
                    amount: 350,
                    currency_code: "usd",
                    variant_id: product.variants[0].id,
                  },
                ],
                rules: { "customer.groups.id": [customerGroup.id] },
              },
              adminHeaders
            )
          ).data.price_list

          let response = await api.get(
            `/store/products/${product.id}?fields=*variants.calculated_price&region_id=${region.id}`,
            storeHeadersWithCustomer
          )

          const expectation = expect.objectContaining({
            id: product.id,
            variants: [
              expect.objectContaining({
                calculated_price: {
                  id: expect.any(String),
                  is_calculated_price_price_list: true,
                  is_calculated_price_tax_inclusive: false,
                  calculated_amount: 350,
                  raw_calculated_amount: {
                    value: "350",
                    precision: 20,
                  },
                  is_original_price_price_list: false,
                  is_original_price_tax_inclusive: false,
                  original_amount: 3000,
                  raw_original_amount: {
                    value: "3000",
                    precision: 20,
                  },
                  currency_code: "usd",
                  calculated_price: {
                    id: expect.any(String),
                    price_list_id: priceList.id,
                    price_list_type: "sale",
                    min_quantity: null,
                    max_quantity: null,
                  },
                  original_price: {
                    id: expect.any(String),
                    price_list_id: null,
                    price_list_type: null,
                    min_quantity: null,
                    max_quantity: null,
                  },
                },
              }),
            ],
          })

          expect(response.status).toEqual(200)
          expect(response.data.product).toEqual(expectation)

          // with only region_id
          response = await api.get(
            `/store/products/${product.id}?region_id=${region.id}`,
            storeHeadersWithCustomer
          )

          expect(response.status).toEqual(200)
          expect(response.data.product).toEqual(expectation)
        })
        it("should list products with prices with a override price list price", async () => {
          const priceList = (
            await api.post(
              `/admin/price-lists`,
              {
                title: "test price list",
                description: "test",
                status: PriceListStatus.ACTIVE,
                type: PriceListType.OVERRIDE,
                prices: [
                  {
                    amount: 350,
                    currency_code: "usd",
                    variant_id: product.variants[0].id,
                  },
                ],
                rules: { "customer.groups.id": [customerGroup.id] },
              },
              adminHeaders
            )
          ).data.price_list

          let response = await api.get(
            `/store/products/${product.id}?fields=*variants.calculated_price&region_id=${region.id}`,
            storeHeadersWithCustomer
          )

          const expectation = expect.objectContaining({
            id: product.id,
            variants: [
              expect.objectContaining({
                calculated_price: {
                  id: expect.any(String),
                  is_calculated_price_price_list: true,
                  is_calculated_price_tax_inclusive: false,
                  calculated_amount: 350,
                  raw_calculated_amount: {
                    value: "350",
                    precision: 20,
                  },
                  is_original_price_price_list: true,
                  is_original_price_tax_inclusive: false,
                  original_amount: 350,
                  raw_original_amount: {
                    value: "350",
                    precision: 20,
                  },
                  currency_code: "usd",
                  calculated_price: {
                    id: expect.any(String),
                    price_list_id: priceList.id,
                    price_list_type: "override",
                    min_quantity: null,
                    max_quantity: null,
                  },
                  original_price: {
                    id: expect.any(String),
                    price_list_id: priceList.id,
                    price_list_type: "override",
                    min_quantity: null,
                    max_quantity: null,
                  },
                },
              }),
            ],
          })

          expect(response.status).toEqual(200)
          expect(response.data.product).toEqual(expectation)

          // with only region_id
          response = await api.get(
            `/store/products/${product.id}?region_id=${region.id}`,
            storeHeadersWithCustomer
          )

          expect(response.status).toEqual(200)
          expect(response.data.product).toEqual(expectation)
        })
}
