// Product export bodies, pinned byte for byte to the commit in ../../sources.json:
// integration-tests/http/__tests__/product/admin/product-export.spec.ts, the six declarations at
// lines 225-459, 461-618, 620-744, 746-840, 842-912 and 914-975.
//
// Nothing inside these bodies is edited, so every name they read arrives from the runner in
// ./product-export.test.mjs. Modules and CommonEvents are the constants the pinned suite imports
// from @medusajs/utils to build the event key it waits on, TestEventUtils only needs
// waitSubscribersExecution, and eventBus is the object handed to it. Both servers here are
// separate processes reached over Admin HTTP, so that wait watches the notification feed instead
// of an in-process emitter. getProductFixture transcribes integration-tests/helpers/fixtures.ts
// without its type annotation, and getCSVContents decodes the exported sheet the way the upstream
// json-2-csv helper does.
//
// BREAKING, as the pinned comment says: the batch endpoints moved to the domain routes, so these
// bodies post to /admin/products/export rather than /admin/batch-jobs, carry the id, field and
// sales channel selectors in the query string with an empty JSON body, and read transaction_id
// back instead of a batch job record.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,baseProduct,proposedProduct,baseRegion,baseTag1,baseTag2,shippingProfile,Modules,CommonEvents,TestEventUtils,eventBus,getCSVContents,getProductFixture}) {
      it("should export a csv file containing the expected products", async () => {
        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        // BREAKING: The batch endpoints moved to the domain routes (admin/batch-jobs -> /admin/products/export). The payload and response changed as well.
        const batchJobRes = await api.post(
          "/admin/products/export",
          {},
          adminHeaders
        )

        const transactionId = batchJobRes.data.transaction_id
        expect(transactionId).toBeTruthy()

        await subscriberExecution
        const notifications = (
          await api.get("/admin/notifications", adminHeaders)
        ).data.notifications

        expect(notifications.length).toBe(1)
        expect(notifications[0]).toEqual(
          expect.objectContaining({
            data: expect.objectContaining({
              title: "Product export",
              description: "Product export completed successfully!",
              file: expect.objectContaining({
                url: expect.stringContaining("-product-exports.csv"),
                filename: expect.any(String),
                mimeType: "text/csv",
              }),
            }),
          })
        )

        const exportedFileContents = await getCSVContents(
          notifications[0].data.file.url
        )

        expect(exportedFileContents).toHaveLength(3)
        expect(exportedFileContents).toEqual(
          expect.arrayContaining([
            {
              "Product Collection Id": expect.any(String),
              "Product Created At": expect.any(String),
              "Product Deleted At": expect.any(String),
              "Product Description": "test-product-description\ntest line 2",
              "Product Discountable": true,
              "Product External Id": expect.any(String),
              "Product Handle": "base-product",
              "Product Height": "",
              "Product Hs Code": "",
              "Product Id": expect.any(String),
              "Product Image 1": "test-image.png",
              "Product Image 2": "test-image-2.png",
              "Product Is Giftcard": false,
              "Product Length": "",
              "Product Material": "",
              "Product Mid Code": "",
              "Product Origin Country": "",
              "Product Status": "draft",
              "Product Subtitle": "",
              "Product Tag 1": "tag-123",
              "Product Tag 2": "tag-456",
              "Product Thumbnail": "test-image.png",
              "Product Title": "Base product",
              "Product Type Id": expect.any(String),
              "Product Updated At": expect.any(String),
              "Product Weight": "",
              "Product Width": "",
              "Variant Allow Backorder": false,
              "Variant Barcode": "",
              "Variant Created At": expect.any(String),
              "Variant Deleted At": expect.any(String),
              "Variant Ean": "",
              "Variant Height": "",
              "Variant Thumbnail": "",
              "Variant Hs Code": "",
              "Variant Id": expect.any(String),
              "Variant Length": "",
              "Variant Manage Inventory": true,
              "Variant Material": "",
              "Variant Metadata": "",
              "Variant Mid Code": "",
              "Variant Image 1": "test-image.png",
              "Variant Image 2": "test-image-2.png",
              "Variant Option 1 Id": expect.any(String),
              "Variant Option 1 Name": "size",
              "Variant Option 1 Value": "large",
              "Variant Option 2 Id": expect.any(String),
              "Variant Option 2 Name": "color",
              "Variant Option 2 Value": "green",
              "Variant Origin Country": "",
              "Variant Price DKK": 30,
              "Variant Price EUR": 45,
              "Variant Price USD": 100,
              "Variant Product Id": expect.any(String),
              "Variant Sku": "",
              "Variant Title": "Test variant",
              "Variant Upc": "",
              "Variant Updated At": expect.any(String),
              "Variant Variant Rank": 0,
              "Variant Weight": "",
              "Variant Width": "",
            },
            {
              "Product Collection Id": expect.any(String),
              "Product Created At": expect.any(String),
              "Product Deleted At": expect.any(String),
              "Product Description": "test-product-description\ntest line 2",
              "Product Discountable": true,
              "Product External Id": expect.any(String),
              "Product Handle": "base-product",
              "Product Height": "",
              "Product Hs Code": "",
              "Product Id": expect.any(String),
              "Product Image 1": "test-image.png",
              "Product Image 2": "test-image-2.png",
              "Product Is Giftcard": false,
              "Product Length": "",
              "Product Material": "",
              "Product Mid Code": "",
              "Product Origin Country": "",
              "Product Status": "draft",
              "Product Subtitle": "",
              "Product Tag 1": "tag-123",
              "Product Tag 2": "tag-456",
              "Product Thumbnail": "test-image.png",
              "Product Title": "Base product",
              "Product Type Id": expect.any(String),
              "Product Updated At": expect.any(String),
              "Product Weight": "",
              "Product Width": "",
              "Variant Allow Backorder": false,
              "Variant Barcode": "",
              "Variant Created At": expect.any(String),
              "Variant Deleted At": expect.any(String),
              "Variant Ean": "",
              "Variant Height": "",
              "Variant Hs Code": "",
              "Variant Thumbnail": "",
              "Variant Id": expect.any(String),
              "Variant Length": "",
              "Variant Manage Inventory": true,
              "Variant Material": "",
              "Variant Metadata": "",
              "Variant Mid Code": "",
              "Variant Image 1": "test-image.png",
              "Variant Image 2": "test-image-2.png",
              "Variant Option 1 Id": expect.any(String),
              "Variant Option 1 Name": "size",
              "Variant Option 1 Value": "small",
              "Variant Option 2 Id": expect.any(String),
              "Variant Option 2 Name": "color",
              "Variant Option 2 Value": "green",
              "Variant Origin Country": "",
              "Variant Price DKK": 50,
              "Variant Price EUR": 65,
              "Variant Price USD": 200,
              "Variant Product Id": expect.any(String),
              "Variant Sku": "",
              "Variant Title": "Test variant 2",
              "Variant Upc": "",
              "Variant Updated At": expect.any(String),
              "Variant Variant Rank": 0,
              "Variant Weight": "",
              "Variant Width": "",
            },
            {
              "Product Collection Id": expect.any(String),
              "Product Created At": expect.any(String),
              "Product Deleted At": expect.any(String),
              "Product Description": "test-product-description",
              "Product Discountable": true,
              "Product External Id": expect.any(String),
              "Product Handle": "proposed-product",
              "Product Height": "",
              "Product Hs Code": "",
              "Product Id": expect.any(String),
              "Product Image 1": "test-image.png",
              "Product Image 2": "test-image-2.png",
              "Product Is Giftcard": false,
              "Product Length": "",
              "Product Material": "",
              "Product Mid Code": "",
              "Product Origin Country": "",
              "Product Status": "proposed",
              "Product Subtitle": "",
              "Product Tag 1": "new-tag",
              "Product Tag 2": "",
              "Product Thumbnail": "test-image.png",
              "Product Title": "Proposed product",
              "Product Type Id": expect.any(String),
              "Product Updated At": expect.any(String),
              "Product Weight": "",
              "Product Width": "",
              "Variant Allow Backorder": false,
              "Variant Barcode": "",
              "Variant Created At": expect.any(String),
              "Variant Deleted At": expect.any(String),
              "Variant Ean": "",
              "Variant Height": "",
              "Variant Hs Code": "",
              "Variant Thumbnail": "",
              "Variant Id": expect.any(String),
              "Variant Length": "",
              "Variant Manage Inventory": true,
              "Variant Material": "",
              "Variant Metadata": "",
              "Variant Mid Code": "",
              "Variant Image 1": "test-image.png",
              "Variant Image 2": "test-image-2.png",
              "Variant Option 1 Id": expect.any(String),
              "Variant Option 1 Name": "size",
              "Variant Option 1 Value": "large",
              "Variant Option 2 Id": expect.any(String),
              "Variant Option 2 Name": "color",
              "Variant Option 2 Value": "green",
              "Variant Origin Country": "",
              "Variant Price DKK": 30,
              "Variant Price EUR": 45,
              "Variant Price USD": 100,
              "Variant Product Id": expect.any(String),
              "Variant Sku": "",
              "Variant Title": "Test variant",
              "Variant Upc": "",
              "Variant Updated At": expect.any(String),
              "Variant Variant Rank": 0,
              "Variant Weight": "",
              "Variant Width": "",
            },
          ])
        )
      })
      it("should export a csv file with categories", async () => {
        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        const batchJobRes = await api.post(
          `/admin/products/export?id=${baseProduct.id}&fields=*categories`,
          {},
          adminHeaders
        )

        const transactionId = batchJobRes.data.transaction_id
        expect(transactionId).toBeTruthy()

        await subscriberExecution
        const notifications = (
          await api.get("/admin/notifications", adminHeaders)
        ).data.notifications

        const exportedFileContents = await getCSVContents(
          notifications[0].data.file.url
        )

        expect(exportedFileContents).toHaveLength(2)
        expect(exportedFileContents).toEqual(
          expect.arrayContaining([
            {
              "Product Category 1": expect.any(String),
              "Product Collection Id": expect.any(String),
              "Product Created At": expect.any(String),
              "Product Deleted At": expect.any(String),
              "Product Description": "test-product-description\ntest line 2",
              "Product Discountable": true,
              "Product External Id": expect.any(String),
              "Product Handle": "base-product",
              "Product Height": "",
              "Product Hs Code": "",
              "Product Id": expect.any(String),
              "Product Image 1": "test-image.png",
              "Product Image 2": "test-image-2.png",
              "Product Is Giftcard": false,
              "Product Length": "",
              "Product Material": "",
              "Product Mid Code": "",
              "Product Origin Country": "",
              "Product Status": "draft",
              "Product Subtitle": "",
              "Product Tag 1": "tag-123",
              "Product Tag 2": "tag-456",
              "Product Thumbnail": "test-image.png",
              "Product Title": "Base product",
              "Product Type Id": expect.any(String),
              "Product Updated At": expect.any(String),
              "Product Weight": "",
              "Product Width": "",
              "Variant Allow Backorder": false,
              "Variant Barcode": "",
              "Variant Created At": expect.any(String),
              "Variant Deleted At": expect.any(String),
              "Variant Ean": "",
              "Variant Height": "",
              "Variant Hs Code": "",
              "Variant Thumbnail": "",
              "Variant Id": expect.any(String),
              "Variant Length": "",
              "Variant Manage Inventory": true,
              "Variant Material": "",
              "Variant Metadata": "",
              "Variant Mid Code": "",
              "Variant Image 1": "test-image.png",
              "Variant Image 2": "test-image-2.png",
              "Variant Option 1 Id": expect.any(String),
              "Variant Option 1 Name": "size",
              "Variant Option 1 Value": "large",
              "Variant Option 2 Id": expect.any(String),
              "Variant Option 2 Name": "color",
              "Variant Option 2 Value": "green",
              "Variant Origin Country": "",
              "Variant Price DKK": 30,
              "Variant Price EUR": 45,
              "Variant Price USD": 100,
              "Variant Product Id": expect.any(String),
              "Variant Sku": "",
              "Variant Title": "Test variant",
              "Variant Upc": "",
              "Variant Updated At": expect.any(String),
              "Variant Variant Rank": 0,
              "Variant Weight": "",
              "Variant Width": "",
            },
            {
              "Product Category 1": expect.any(String),
              "Product Collection Id": expect.any(String),
              "Product Created At": expect.any(String),
              "Product Deleted At": expect.any(String),
              "Product Description": "test-product-description\ntest line 2",
              "Product Discountable": true,
              "Product External Id": expect.any(String),
              "Product Handle": "base-product",
              "Product Height": "",
              "Product Hs Code": "",
              "Product Id": expect.any(String),
              "Product Image 1": "test-image.png",
              "Product Image 2": "test-image-2.png",
              "Product Is Giftcard": false,
              "Product Length": "",
              "Product Material": "",
              "Product Mid Code": "",
              "Product Origin Country": "",
              "Product Status": "draft",
              "Product Subtitle": "",
              "Product Tag 1": "tag-123",
              "Product Tag 2": "tag-456",
              "Product Thumbnail": "test-image.png",
              "Product Title": "Base product",
              "Product Type Id": expect.any(String),
              "Product Updated At": expect.any(String),
              "Product Weight": "",
              "Product Width": "",
              "Variant Thumbnail": "",
              "Variant Allow Backorder": false,
              "Variant Barcode": "",
              "Variant Created At": expect.any(String),
              "Variant Deleted At": expect.any(String),
              "Variant Ean": "",
              "Variant Height": "",
              "Variant Hs Code": "",
              "Variant Id": expect.any(String),
              "Variant Length": "",
              "Variant Manage Inventory": true,
              "Variant Material": "",
              "Variant Metadata": "",
              "Variant Mid Code": "",
              "Variant Image 1": "test-image.png",
              "Variant Image 2": "test-image-2.png",
              "Variant Option 1 Id": expect.any(String),
              "Variant Option 1 Name": "size",
              "Variant Option 1 Value": "small",
              "Variant Option 2 Id": expect.any(String),
              "Variant Option 2 Name": "color",
              "Variant Option 2 Value": "green",
              "Variant Origin Country": "",
              "Variant Price DKK": 50,
              "Variant Price EUR": 65,
              "Variant Price USD": 200,
              "Variant Product Id": expect.any(String),
              "Variant Sku": "",
              "Variant Title": "Test variant 2",
              "Variant Upc": "",
              "Variant Updated At": expect.any(String),
              "Variant Variant Rank": 0,
              "Variant Weight": "",
              "Variant Width": "",
            },
          ])
        )
      })
      it("should export a csv file with region prices", async () => {
        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        const productWithRegionPrices = (
          await api.post(
            "/admin/products",
            getProductFixture({
              title: "Product with prices",
              shipping_profile_id: shippingProfile.id,
              tags: [{ id: baseTag1.id }, { id: baseTag2.id }],
              variants: [
                {
                  title: "Test variant",
                  prices: [
                    {
                      currency_code: "usd",
                      amount: 100,
                    },
                    {
                      currency_code: "usd",
                      rules: {
                        region_id: baseRegion.id,
                      },
                      amount: 45,
                    },
                  ],
                  options: {
                    size: "large",
                    color: "green",
                  },
                },
              ],
            }),
            adminHeaders
          )
        ).data.product

        const batchJobRes = await api.post(
          "/admin/products/export?id=" + productWithRegionPrices.id,
          {},
          adminHeaders
        )

        const transactionId = batchJobRes.data.transaction_id
        expect(transactionId).toBeTruthy()

        await subscriberExecution
        const notifications = (
          await api.get("/admin/notifications", adminHeaders)
        ).data.notifications

        const exportedFileContents = await getCSVContents(
          notifications[0].data.file.url
        )
        expect(exportedFileContents).toHaveLength(1)
        expect(exportedFileContents).toEqual(
          expect.arrayContaining([
            {
              "Product Collection Id": expect.any(String),
              "Product Created At": expect.any(String),
              "Product Deleted At": expect.any(String),
              "Product Description": "test-product-description",
              "Product Discountable": true,
              "Product External Id": expect.any(String),
              "Product Handle": "product-with-prices",
              "Product Height": "",
              "Product Hs Code": "",
              "Product Id": expect.any(String),
              "Product Image 1": "test-image.png",
              "Product Image 2": "test-image-2.png",
              "Product Is Giftcard": false,
              "Product Length": "",
              "Product Material": "",
              "Product Mid Code": "",
              "Product Origin Country": "",
              "Product Status": "draft",
              "Product Subtitle": "",
              "Product Tag 1": "tag-123",
              "Product Tag 2": "tag-456",
              "Product Thumbnail": "test-image.png",
              "Product Title": "Product with prices",
              "Product Type Id": expect.any(String),
              "Product Updated At": expect.any(String),
              "Product Weight": "",
              "Product Width": "",
              "Variant Allow Backorder": false,
              "Variant Barcode": "",
              "Variant Created At": expect.any(String),
              "Variant Deleted At": expect.any(String),
              "Variant Ean": "",
              "Variant Height": "",
              "Variant Hs Code": "",
              "Variant Id": expect.any(String),
              "Variant Length": "",
              "Variant Manage Inventory": true,
              "Variant Material": "",
              "Variant Metadata": "",
              "Variant Mid Code": "",
              "Variant Thumbnail": "",
              "Variant Image 1": "test-image.png",
              "Variant Image 2": "test-image-2.png",
              "Variant Option 1 Id": expect.any(String),
              "Variant Option 1 Name": "size",
              "Variant Option 1 Value": "large",
              "Variant Option 2 Id": expect.any(String),
              "Variant Option 2 Name": "color",
              "Variant Option 2 Value": "green",
              "Variant Origin Country": "",
              "Variant Price Test Region [USD]": 45,
              "Variant Price USD": 100,
              "Variant Product Id": expect.any(String),
              "Variant Sku": "",
              "Variant Title": "Test variant",
              "Variant Upc": "",
              "Variant Updated At": expect.any(String),
              "Variant Variant Rank": 0,
              "Variant Weight": "",
              "Variant Width": "",
            },
          ])
        )
      })
      it("should export a csv file filtered by specific products", async () => {
        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        // BREAKING: We don't support setting batch size in the export anymore
        const batchJobRes = await api.post(
          `/admin/products/export?id=${proposedProduct.id}`,
          {},
          adminHeaders
        )

        const transactionId = batchJobRes.data.transaction_id
        expect(transactionId).toBeTruthy()

        await subscriberExecution
        const notifications = (
          await api.get("/admin/notifications", adminHeaders)
        ).data.notifications

        expect(notifications.length).toBe(1)

        const exportedFileContents = await getCSVContents(
          notifications[0].data.file.url
        )

        expect(exportedFileContents).toHaveLength(1)
        expect(exportedFileContents).toEqual(
          expect.arrayContaining([
            {
              "Product Collection Id": expect.any(String),
              "Product Created At": expect.any(String),
              "Product Deleted At": expect.any(String),
              "Product Description": "test-product-description",
              "Product Discountable": true,
              "Product External Id": expect.any(String),
              "Product Handle": "proposed-product",
              "Product Height": "",
              "Product Hs Code": "",
              "Product Id": expect.any(String),
              "Product Image 1": "test-image.png",
              "Product Image 2": "test-image-2.png",
              "Product Is Giftcard": false,
              "Product Length": "",
              "Product Material": "",
              "Product Mid Code": "",
              "Product Origin Country": "",
              "Product Status": "proposed",
              "Product Subtitle": "",
              "Product Tag 1": "new-tag",
              "Product Thumbnail": "test-image.png",
              "Product Title": "Proposed product",
              "Product Type Id": expect.any(String),
              "Product Updated At": expect.any(String),
              "Product Weight": "",
              "Product Width": "",
              "Variant Allow Backorder": false,
              "Variant Barcode": "",
              "Variant Created At": expect.any(String),
              "Variant Deleted At": expect.any(String),
              "Variant Ean": "",
              "Variant Height": "",
              "Variant Hs Code": "",
              "Variant Id": expect.any(String),
              "Variant Length": "",
              "Variant Manage Inventory": true,
              "Variant Material": "",
              "Variant Metadata": "",
              "Variant Mid Code": "",
              "Variant Thumbnail": "",
              "Variant Image 1": "test-image.png",
              "Variant Image 2": "test-image-2.png",
              "Variant Option 1 Id": expect.any(String),
              "Variant Option 1 Name": "size",
              "Variant Option 1 Value": "large",
              "Variant Option 2 Id": expect.any(String),
              "Variant Option 2 Name": "color",
              "Variant Option 2 Value": "green",
              "Variant Origin Country": "",
              "Variant Price DKK": 30,
              "Variant Price EUR": 45,
              "Variant Price USD": 100,
              "Variant Product Id": expect.any(String),
              "Variant Sku": "",
              "Variant Title": "Test variant",
              "Variant Upc": "",
              "Variant Updated At": expect.any(String),
              "Variant Variant Rank": 0,
              "Variant Weight": "",
              "Variant Width": "",
            },
          ])
        )
      })
      it("should export a csv file filtered by sales channel id", async () => {
        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        // Create a sales channel
        const salesChannel = (
          await api.post(
            "/admin/sales-channels",
            { name: "Test Sales Channel" },
            adminHeaders
          )
        ).data.sales_channel

        // Create a product associated with the sales channel
        const productInSalesChannel = (
          await api.post(
            "/admin/products",
            getProductFixture({
              title: "Product in sales channel",
              shipping_profile_id: shippingProfile.id,
            }),
            adminHeaders
          )
        ).data.product

        // Associate the product with the sales channel
        await api.post(
          `/admin/sales-channels/${salesChannel.id}/products`,
          { add: [productInSalesChannel.id] },
          adminHeaders
        )

        // Export products filtered by sales channel id
        const batchJobRes = await api.post(
          `/admin/products/export?sales_channel_id=${salesChannel.id}`,
          {},
          adminHeaders
        )

        const transactionId = batchJobRes.data.transaction_id
        expect(transactionId).toBeTruthy()

        await subscriberExecution
        const notifications = (
          await api.get("/admin/notifications", adminHeaders)
        ).data.notifications

        expect(notifications.length).toBe(1)

        const exportedFileContents = await getCSVContents(
          notifications[0].data.file.url
        )

        // Should only export the product in the sales channel, not baseProduct or proposedProduct
        expect(exportedFileContents).toHaveLength(1)
        expect(exportedFileContents[0]).toEqual(
          expect.objectContaining({
            "Product Title": "Product in sales channel",
            "Product Handle": "product-in-sales-channel",
          })
        )

        // Verify that baseProduct and proposedProduct are not in the export
        const exportedProductTitles = exportedFileContents.map(
          (row) => row["Product Title"]
        )
        expect(exportedProductTitles).not.toContain("Base product")
        expect(exportedProductTitles).not.toContain("Proposed product")
      })
      it("should perfectly align array columns (images/variants) when batches differ", async () => {
        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        const productWithOneImage = (
          await api.post(
            "/admin/products",
            getProductFixture({
              title: "Product with one image",
              images: [{ url: "test-image.png" }],
              shipping_profile_id: shippingProfile.id,
            }),
            adminHeaders
          )
        ).data.product

        const productWithThreeImages = (
          await api.post(
            "/admin/products",
            getProductFixture({
              title: "Product with three images",
              images: [{ url: "test-image.png" }, { url: "test-image-2.png" }, { url: "test-image-3.png" }],
              shipping_profile_id: shippingProfile.id,
            }),
            adminHeaders
          )
        ).data.product

        const batchJobRes = await api.post(
          `/admin/products/export?id[]=${productWithOneImage.id}&id[]=${productWithThreeImages.id}`,
          {},
          adminHeaders
        )

        expect(batchJobRes.data.transaction_id).toBeTruthy()

        await subscriberExecution
        const notifications = (
          await api.get("/admin/notifications", adminHeaders)
        ).data.notifications

        const exportedFileContents = await getCSVContents(
          notifications[0].data.file.url
        )

        const row1 = exportedFileContents.find(
          (r) => r["Product Title"] === "Product with one image"
        )
        const row2 = exportedFileContents.find(
          (r) => r["Product Title"] === "Product with three images"
        )

        expect(row1["Product Image 1"]).toEqual("test-image.png")
        expect(row1["Product Image 2"]).toEqual("")
        expect(row1["Product Image 3"]).toEqual("")

        expect(row2["Product Image 1"]).toEqual("test-image.png")
        expect(row2["Product Image 2"]).toEqual("test-image-2.png")
        expect(row2["Product Image 3"]).toEqual("test-image-3.png")
      })
}
