import {it} from "node:test"
import {expect} from "expect"

// Every body below is byte-verbatim from the pinned commit in ../../sources.json, lines 189-484 of
// integration-tests/http/__tests__/product/admin/product-imports.spec.ts, with the upstream
// indentation kept. ./imports-roundtrip.test.mjs passes each free identifier below.
//
// The pinned spec wraps this one declaration in a forEach over two delimiter rows (spec lines
// 177-188). That loop lives in the runner instead, which calls cases once per row so both titles
// register in the same describe, exactly as upstream. The loop rows are carried in the runner
// unchanged from those lines.
//
// Unlike ../catalog-admin/product-import-roundtrip-cases.mts, which pins the same test from
// product-import.spec.ts at 186-474, this declaration uses the plural imports endpoints and
// creates the upload through fileModule.createFiles before handing the key to the pinned
// multipart helper. The runner files that upload through Admin so no call under test is replaced.
//
// This file is .mts because the pinned body annotates two callbacks, (option: any) and (row: any).
// Node strips the annotations on load; the body text itself is untouched.
export function cases({api,adminHeaders,fs,path,__dirname,fileModule,getUploadReq,prepareCSVForImport,csv2json,json2csv,TestEventUtils,eventBus,Modules,CommonEvents,baseProduct,baseCollection,testcase}) {
        it(`should import a previously exported products CSV file ${testcase.name}`, async () => {
          const subscriberExecution = TestEventUtils.waitSubscribersExecution(
            `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
            eventBus
          )

          let fileContent = await fs.readFile(
            path.join(__dirname, "__fixtures__", testcase.file),
            { encoding: "utf-8" }
          )

          fileContent = fileContent.replace(
            /prod_01J44RRJZ3M5F63NY82434RNM5/g,
            baseProduct.id
          )
          fileContent = fileContent.replace(
            /variant_01J44RRJZW1T9KQB6XG7Q6K61F/g,
            baseProduct.variants[0].id
          )

          fileContent = fileContent.replace(/pcol_\w*\d*/g, baseCollection.id)
          fileContent = fileContent.replace(/ptyp_\w*\d*/g, baseType.id)
          fileContent = fileContent.replace(/tag-123/g, baseTag1.id)
          fileContent = fileContent.replace(/tag-456/g, baseTag3.id)
          fileContent = fileContent.replace(/new-tag/g, newTag.id)

          fileContent = fileContent.replace(
            /import-shipping-profile*/g,
            shippingProfile.id
          )

          let csvContents = prepareCSVForImport(fileContent, testcase.delimiter)

          // Mirror a real export round-trip: the exporter now emits option ids,
          // so the re-import LINKS base-product's existing (exclusive) options
          // instead of recreating them. Without the ids the import would create
          // fresh options, orphaning the originals (which are then garbage
          // collected) and dropping the variants' option values. The created
          // row (proposed-product) keeps empty ids so new options are created.
          const sizeOptionId = baseProduct.options.find(
            (option: any) => option.title === "size"
          )!.id
          const colorOptionId = baseProduct.options.find(
            (option: any) => option.title === "color"
          )!.id
          const rowsWithOptionIds = csv2json(csvContents)
          rowsWithOptionIds.forEach((row: any) => {
            // Set the id columns on EVERY row (empty for non-base rows). If a
            // row is left without the key, json2csv serializes it as the string
            // "undefined", which the importer would treat as a real option id.
            const isBaseProduct = row["Product Id"] === baseProduct.id
            row["Variant Option 1 Id"] = isBaseProduct ? sizeOptionId : ""
            row["Variant Option 2 Id"] = isBaseProduct ? colorOptionId : ""
          })
          csvContents = json2csv(rowsWithOptionIds)

          const { id } = await fileModule.createFiles({
            filename: "test.csv",
            content: csvContents,
            mimeType: "text/csv",
          })

          const { body, meta } = getUploadReq({
            name: "test.csv",
            key: id,
            size: csvContents.length,
          })

          // BREAKING: The batch endpoints moved to the domain routes (admin/batch-jobs -> /admin/products/import). The payload and response changed as well.
          const batchJobRes = await api.post(
            "/admin/products/imports",
            body,
            meta
          )

          const transactionId = batchJobRes.data.transaction_id
          expect(transactionId).toBeTruthy()
          expect(batchJobRes.data.summary).toEqual({
            toCreate: 1,
            toUpdate: 1,
          })

          await api.post(
            `/admin/products/imports/${transactionId}/confirm`,
            {},
            meta
          )

          await subscriberExecution
          const notifications = (
            await api.get("/admin/notifications", adminHeaders)
          ).data.notifications

          expect(notifications.length).toBe(1)
          expect(notifications[0]).toEqual(
            expect.objectContaining({
              data: expect.objectContaining({
                title: "Product import",
                description: `Product import of file test.csv completed successfully!`,
              }),
            })
          )

          const dbProducts = (await api.get("/admin/products", adminHeaders))
            .data.products

          expect(dbProducts).toHaveLength(2)
          expect(dbProducts[0]).toEqual(
            expect.objectContaining({
              id: baseProduct.id,
              handle: "base-product",
              is_giftcard: false,
              thumbnail: "test-image.png",
              status: "draft",
              description: "test-product-description\ntest line 2",
              options: expect.arrayContaining([
                expect.objectContaining({
                  title: "size",
                  values: expect.arrayContaining([
                    expect.objectContaining({
                      value: "large",
                    }),
                    expect.objectContaining({
                      value: "small",
                    }),
                  ]),
                }),
                expect.objectContaining({
                  title: "color",
                  values: expect.arrayContaining([
                    expect.objectContaining({
                      value: "green",
                    }),
                  ]),
                }),
              ]),
              images: expect.arrayContaining([
                expect.objectContaining({
                  url: "test-image.png",
                }),
                expect.objectContaining({
                  url: "test-image-2.png",
                }),
              ]),
              tags: [
                expect.objectContaining({
                  id: baseTag1.id,
                }),
                expect.objectContaining({
                  id: baseTag3.id,
                }),
              ],
              type: expect.objectContaining({
                id: baseType.id,
              }),
              collection: expect.objectContaining({
                id: baseCollection.id,
              }),
              variants: expect.arrayContaining([
                expect.objectContaining({
                  title: "Test variant",
                  allow_backorder: false,
                  manage_inventory: true,
                  prices: expect.arrayContaining([
                    expect.objectContaining({
                      currency_code: "dkk",
                      amount: 30,
                    }),
                    expect.objectContaining({
                      currency_code: "eur",
                      amount: 45,
                    }),
                    expect.objectContaining({
                      currency_code: "usd",
                      amount: 100,
                    }),
                  ]),
                  options: expect.arrayContaining([
                    expect.objectContaining({
                      value: "large",
                    }),
                    expect.objectContaining({
                      value: "green",
                    }),
                  ]),
                }),
                expect.objectContaining({
                  title: "Test variant 2",
                  allow_backorder: false,
                  manage_inventory: true,
                  prices: expect.arrayContaining([
                    expect.objectContaining({
                      currency_code: "dkk",
                      amount: 50,
                    }),
                    expect.objectContaining({
                      currency_code: "eur",
                      amount: 65,
                    }),
                    expect.objectContaining({
                      currency_code: "usd",
                      amount: 200,
                    }),
                  ]),
                  options: expect.arrayContaining([
                    expect.objectContaining({
                      value: "small",
                    }),
                    expect.objectContaining({
                      value: "green",
                    }),
                  ]),
                }),
              ]),
              created_at: expect.any(String),
              updated_at: expect.any(String),
            })
          )

          expect(dbProducts[1]).toEqual(
            expect.objectContaining({
              id: expect.any(String),
              handle: "proposed-product",
              is_giftcard: false,
              thumbnail: "test-image.png",
              status: "proposed",
              description: "test-product-description",
              options: expect.arrayContaining([
                expect.objectContaining({
                  title: "size",
                  values: expect.arrayContaining([
                    expect.objectContaining({
                      value: "large",
                    }),
                  ]),
                }),
                expect.objectContaining({
                  title: "color",
                  values: expect.arrayContaining([
                    expect.objectContaining({
                      value: "green",
                    }),
                  ]),
                }),
              ]),
              images: expect.arrayContaining([
                expect.objectContaining({
                  url: "test-image.png",
                }),
                expect.objectContaining({
                  url: "test-image-2.png",
                }),
              ]),
              tags: [
                expect.objectContaining({
                  value: "new-tag",
                }),
              ],
              type: expect.objectContaining({
                id: baseType.id,
              }),
              collection: null,
              variants: expect.arrayContaining([
                expect.objectContaining({
                  title: "Test variant",
                  allow_backorder: false,
                  manage_inventory: true,
                  prices: expect.arrayContaining([
                    expect.objectContaining({
                      currency_code: "dkk",
                      amount: 30,
                    }),
                    expect.objectContaining({
                      currency_code: "eur",
                      amount: 45,
                    }),
                    expect.objectContaining({
                      currency_code: "usd",
                      amount: 100,
                    }),
                  ]),
                  options: expect.arrayContaining([
                    expect.objectContaining({
                      value: "large",
                    }),
                    expect.objectContaining({
                      value: "green",
                    }),
                  ]),
                }),
              ]),
              created_at: expect.any(String),
              updated_at: expect.any(String),
            })
          )
        })
}
