// Native Admin product image behavior, pinned verbatim from
// integration-tests/http/__tests__/product/admin/product.spec.ts at 099ee0fc6e36300f7b5d654fbfd157ab573014e9.
// Kept rows are image rank ordering on list and detail reads, image replacement on update
// and image removal on an empty array. Variant image batch suites belong to other slices
// and upload.spec.ts is excluded because its flow needs multipart file-provider uploads.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,baseProduct,baseTag1,baseType}) {
        it("returns a list of products with images ordered by rank", async () => {
          const res = await api.get("/admin/products", adminHeaders)

          expect(res.status).toEqual(200)
          expect(res.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: baseProduct.id,
                images: expect.arrayContaining([
                  expect.objectContaining({ url: "image-one", rank: 0 }),
                  expect.objectContaining({ url: "image-two", rank: 1 }),
                ]),
              }),
            ])
          )
        })
        it("should get a product with images ordered by rank", async () => {
          const res = await api.get(
            `/admin/products/${baseProduct.id}`,
            adminHeaders
          )

          expect(res.data.product.images).toEqual(
            expect.arrayContaining([
              expect.objectContaining({ url: "image-one", rank: 0 }),
              expect.objectContaining({ url: "image-two", rank: 1 }),
            ])
          )
        })
        it("updates a product (update prices, tags, update status, delete collection, delete type, replaces images)", async () => {
          const payload = {
            collection_id: null,
            title: "Test an update",
            variants: [
              {
                id: baseProduct.variants[0].id,
                title: "New variant",
                barcode: "test-barcode",
                ean: "test-ean",
                upc: "test-upc",
                prices: [
                  {
                    currency_code: "usd",
                    amount: 200,
                  },
                  {
                    currency_code: "eur",
                    amount: 65,
                  },
                  {
                    currency_code: "dkk",
                    amount: 50,
                  },
                ],
              },
            ],
            tags: [{ id: baseTag1.id }],
            images: [{ url: "test-image-2.png" }],
            status: "published",
          }

          const response = await api
            .post(`/admin/products/${baseProduct.id}`, payload, adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)

          expect(response.data.product).toEqual(
            expect.objectContaining({
              id: baseProduct.id,
              title: "Test an update",
              created_at: expect.any(String),
              description: "test-product-description",
              discountable: true,
              // TODO: Do an update on the name, see if the handle is constant
              handle: "base-product",
              images: expect.arrayContaining([
                expect.objectContaining({
                  created_at: expect.any(String),
                  id: expect.stringMatching(/^img_*/),
                  updated_at: expect.any(String),
                  url: "test-image-2.png",
                }),
              ]),
              is_giftcard: false,
              options: expect.arrayContaining([
                expect.objectContaining({
                  created_at: expect.any(String),
                  id: expect.stringMatching(/^opt_*/),
                  title: "size",
                  values: expect.arrayContaining([
                    expect.objectContaining({ value: "large" }),
                  ]),
                  updated_at: expect.any(String),
                }),
              ]),
              // // profile_id: expect.stringMatching(/^sp_*/),
              status: "published",
              tags: expect.arrayContaining([
                expect.objectContaining({
                  created_at: expect.any(String),
                  // TODO: Check how v1 tags update worked. Is it a full replacement, or something else? Why do we expect tag1 here?
                  // id: "tag1",
                  updated_at: expect.any(String),
                  value: "123",
                }),
              ]),
              // TODO: Decide how to handle the thumbnail on update
              // thumbnail: "test-image-2.png",
              type: expect.objectContaining({
                id: baseType.id,
                created_at: expect.any(String),
                updated_at: expect.any(String),
                value: baseType.value,
              }),
              type_id: baseType.id,
              updated_at: expect.any(String),
              variants: expect.arrayContaining([
                expect.objectContaining({
                  allow_backorder: false,
                  barcode: "test-barcode",
                  ean: "test-ean",
                  upc: "test-upc",
                  created_at: expect.any(String),
                  id: baseProduct.variants[0].id,
                  manage_inventory: true,
                  options: expect.arrayContaining([
                    expect.objectContaining({
                      id: expect.stringMatching(/^optval_*/),
                      value: "large",
                    }),
                  ]),
                  origin_country: null,
                  prices: expect.arrayContaining([
                    expect.objectContaining({
                      amount: 200,
                      created_at: expect.any(String),
                      currency_code: "usd",
                    }),
                    expect.objectContaining({
                      amount: 65,
                      created_at: expect.any(String),
                      currency_code: "eur",
                    }),
                    expect.objectContaining({
                      amount: 50,
                      created_at: expect.any(String),
                      currency_code: "dkk",
                    }),
                  ]),
                  product_id: baseProduct.id,
                  title: "New variant",
                  updated_at: expect.any(String),
                }),
              ]),
            })
          )
        })
        it("updates product (removes images when empty array included)", async () => {
          const payload = {
            images: [],
          }

          const response = await api
            .post(`/admin/products/${baseProduct.id}`, payload, adminHeaders)
            .catch((err) => {
              console.log(err)
            })

          expect(response.status).toEqual(200)
          expect(response.data.product.images.length).toEqual(0)
        })
}
