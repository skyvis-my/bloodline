import {it} from "node:test"
import {expect} from "expect"

// The pinned spec resolves Medusa's event bus in process, imports CommonEvents and
// Modules from @medusajs/utils, builds products with the shared getProductFixture helper
// and decodes the sheet with json-2-csv. The contract runner only has Admin HTTP and three
// dependencies, so the paired runner supplies those names. Every request, filter and
// assertion inside the cases below is the original text.
export function cases({api,adminHeaders,inventoryItem1,inventoryItem2,stockLocation1,Modules,CommonEvents,TestEventUtils,eventBus,getCSVContents,getProductFixture}) {
      it("should export a csv file containing the inventory levels per location", async () => {
        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        const exportRes = await api.post(
          "/admin/inventory-items/export",
          {},
          adminHeaders
        )

        const transactionId = exportRes.data.transaction_id
        expect(transactionId).toBeTruthy()

        await subscriberExecution
        const notifications = (
          await api.get("/admin/notifications", adminHeaders)
        ).data.notifications

        expect(notifications.length).toBe(1)
        expect(notifications[0]).toEqual(
          expect.objectContaining({
            data: expect.objectContaining({
              title: "Inventory export",
              description: "Inventory export completed successfully!",
              file: expect.objectContaining({
                url: expect.stringContaining("-inventory-item-exports.csv"),
                filename: expect.any(String),
                mimeType: "text/csv",
              }),
            }),
          })
        )

        const exportedFileContents = await getCSVContents(
          notifications[0].data.file.url
        )

        expect(exportedFileContents).toHaveLength(2)
        expect(
          Object.keys(exportedFileContents[0]).some((column) =>
            column.includes("Incoming Quantity")
          )
        ).toBe(false)
        expect(exportedFileContents).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              "Item Id": inventoryItem1.id,
              "Item Sku": "SHIRT",
              "Item Title": "Shirt",
              "Item Stocked Quantity": 30,
              "Item Reserved Quantity": 0,
              "Location [Location 1] Stocked Quantity": 10,
              "Location [Location 1] Reserved Quantity": 0,
              "Location [Location 1] Available Quantity": 10,
              "Location [Location 2] Stocked Quantity": 20,
              "Location [Location 2] Reserved Quantity": 0,
              "Location [Location 2] Available Quantity": 20,
            }),
            expect.objectContaining({
              "Item Id": inventoryItem2.id,
              "Item Sku": "PANTS",
              "Item Title": "Pants",
              "Item Stocked Quantity": 30,
              "Item Reserved Quantity": 0,
              "Location [Location 1] Stocked Quantity": "",
              "Location [Location 1] Reserved Quantity": "",
              "Location [Location 1] Available Quantity": "",
              "Location [Location 2] Stocked Quantity": 30,
              "Location [Location 2] Reserved Quantity": 0,
              "Location [Location 2] Available Quantity": 30,
            }),
          ])
        )
      })
      it("should export a csv file filtered by specific inventory items", async () => {
        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        const exportRes = await api.post(
          `/admin/inventory-items/export?id=${inventoryItem2.id}`,
          {},
          adminHeaders
        )

        const transactionId = exportRes.data.transaction_id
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
        expect(exportedFileContents[0]).toEqual(
          expect.objectContaining({
            "Item Id": inventoryItem2.id,
            "Item Sku": "PANTS",
          })
        )
      })
      it("should include the barcodes of the linked product variant", async () => {
        const shippingProfile = (
          await api.post(
            `/admin/shipping-profiles`,
            { name: "Test", type: "default" },
            adminHeaders
          )
        ).data.shipping_profile

        await api.post(
          "/admin/products",
          getProductFixture({
            title: "Barcode product",
            shipping_profile_id: shippingProfile.id,
            variants: [
              {
                title: "Barcode variant",
                sku: "BARCODE-SHIRT",
                barcode: "123456789012",
                ean: "4006381333931",
                upc: "036000291452",
                prices: [{ currency_code: "usd", amount: 100 }],
                options: { size: "large", color: "green" },
              },
            ],
          }),
          adminHeaders
        )

        const inventoryItems = (
          await api.get("/admin/inventory-items?q=BARCODE-SHIRT", adminHeaders)
        ).data.inventory_items

        expect(inventoryItems).toHaveLength(1)

        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        const exportRes = await api.post(
          `/admin/inventory-items/export?id=${inventoryItems[0].id}`,
          {},
          adminHeaders
        )

        expect(exportRes.data.transaction_id).toBeTruthy()

        await subscriberExecution
        const notifications = (
          await api.get("/admin/notifications", adminHeaders)
        ).data.notifications

        const exportedFileContents = await getCSVContents(
          notifications[0].data.file.url
        )

        expect(exportedFileContents).toHaveLength(1)
        expect(exportedFileContents[0]).toEqual(
          expect.objectContaining({
            "Item Sku": "BARCODE-SHIRT",
            // csv2json parses digit-only values back as numbers
            "Variant Barcode": 123456789012,
            "Variant Ean": 4006381333931,
            "Variant Upc": "036000291452",
          })
        )
      })
      it("should fan out to one row per linked variant", async () => {
        const sharedItem = (
          await api.post(
            `/admin/inventory-items`,
            {
              sku: "SHARED-ITEM",
              title: "Shared item",
              location_levels: [
                { location_id: stockLocation1.id, stocked_quantity: 50 },
              ],
            },
            adminHeaders
          )
        ).data.inventory_item

        const shippingProfile = (
          await api.post(
            `/admin/shipping-profiles`,
            { name: "Test", type: "default" },
            adminHeaders
          )
        ).data.shipping_profile

        await api.post(
          "/admin/products",
          getProductFixture({
            title: "Bundle product",
            shipping_profile_id: shippingProfile.id,
            variants: [
              {
                title: "Variant one",
                sku: "BUNDLE-V1",
                barcode: "111111111111",
                prices: [{ currency_code: "usd", amount: 100 }],
                options: { size: "large", color: "green" },
                manage_inventory: true,
                inventory_items: [
                  { inventory_item_id: sharedItem.id, required_quantity: 1 },
                ],
              },
              {
                title: "Variant two",
                sku: "BUNDLE-V2",
                barcode: "222222222222",
                prices: [{ currency_code: "usd", amount: 200 }],
                options: { size: "small", color: "green" },
                manage_inventory: true,
                inventory_items: [
                  { inventory_item_id: sharedItem.id, required_quantity: 1 },
                ],
              },
            ],
          }),
          adminHeaders
        )

        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        const exportRes = await api.post(
          `/admin/inventory-items/export?id=${sharedItem.id}`,
          {},
          adminHeaders
        )

        expect(exportRes.data.transaction_id).toBeTruthy()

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
            expect.objectContaining({
              "Item Id": sharedItem.id,
              "Item Sku": "SHARED-ITEM",
              "Variant Id": expect.stringContaining("variant_"),
              "Variant Title": "Variant one",
              "Variant Barcode": 111111111111,
              "Location [Location 1] Stocked Quantity": 50,
            }),
            expect.objectContaining({
              "Item Id": sharedItem.id,
              "Item Sku": "SHARED-ITEM",
              "Variant Id": expect.stringContaining("variant_"),
              "Variant Title": "Variant two",
              "Variant Barcode": 222222222222,
              "Location [Location 1] Stocked Quantity": 50,
            }),
          ])
        )
      })
      it("should export a csv file filtered by location", async () => {
        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        const exportRes = await api.post(
          `/admin/inventory-items/export?location_levels[location_id]=${stockLocation1.id}`,
          {},
          adminHeaders
        )

        const transactionId = exportRes.data.transaction_id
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
        expect(exportedFileContents[0]).toEqual(
          expect.objectContaining({
            "Item Id": inventoryItem1.id,
            "Item Sku": "SHIRT",
          })
        )
      })
}
