import {it} from "node:test"
import {expect} from "expect"
const ProductStatus = {PUBLISHED:"published"}
const ApiKeyType = {PUBLISHABLE:"publishable"}

export function cases({api,publishableKey,salesChannel1,salesChannel2,adminHeaders,storeHeaders,
  product1,product2,variant1,variant2,region,getContainer}) {
      it("returns variants associated with the publishable key sales channel", async () => {
        await api.post(
          `/admin/api-keys/${publishableKey.id}/sales-channels`,
          { add: [salesChannel1.id] },
          adminHeaders
        )

        const response = await api.get("/store/product-variants", storeHeaders)

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.variants).toEqual([
          expect.objectContaining({
            id: variant1.id,
            product_id: product1.id,
          }),
        ])
      })
      it("allows overriding the sales channel when it is within publishable key scope", async () => {
        await api.post(
          `/admin/api-keys/${publishableKey.id}/sales-channels`,
          { add: [salesChannel1.id, salesChannel2.id] },
          adminHeaders
        )

        const response = await api.get(
          `/store/product-variants?sales_channel_id[]=${salesChannel2.id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.variants).toEqual([
          expect.objectContaining({
            id: variant2.id,
            product_id: product2.id,
          }),
        ])
      })
      it("throws when filtering by a sales channel outside publishable key scope", async () => {
        await api.post(
          `/admin/api-keys/${publishableKey.id}/sales-channels`,
          { add: [salesChannel1.id] },
          adminHeaders
        )

        const error = await api
          .get(
            `/store/product-variants?sales_channel_id[]=${salesChannel2.id}`,
            storeHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
        expect(error.response.data.message).toEqual(
          "Requested sales channel is not part of the publishable key"
        )
      })
      it("retrieves a variant available to the publishable key", async () => {
        const response = await api.get(
          `/store/product-variants/${variant1.id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.variant).toEqual(
          expect.objectContaining({
            id: variant1.id,
            product_id: product1.id,
          })
        )
      })
      it("returns 404 when the variant is not available in the publishable key scope", async () => {
        const error = await api
          .get(`/store/product-variants/${variant2.id}`, storeHeaders)
          .catch((e) => e)

        expect(error.response.status).toEqual(404)
        expect(error.response.data.message).toEqual(
          `Product variant with id: ${variant2.id} was not found`
        )
      })
      it("returns 404 when the variant does not exist", async () => {
        const error = await api
          .get(`/store/product-variants/not-real`, storeHeaders)
          .catch((e) => e)

        expect(error.response.status).toEqual(404)
        expect(error.response.data.message).toEqual(
          "Product variant with id: not-real was not found"
        )
      })
      it("returns calculated price data when requested", async () => {
        const response = await api.get(
          `/store/product-variants/${variant1.id}?region_id=${region.id}&fields=calculated_price`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.variant).toEqual(
          expect.objectContaining({
            id: variant1.id,
            calculated_price: expect.objectContaining({
              calculated_amount: expect.any(Number),
              currency_code: "usd",
            }),
          })
        )
      })
      it("returns inventory quantity scoped to publishable key sales channel", async () => {
        const container = getContainer()
        const channelService = container.resolve("sales_channel")
        const locationService = container.resolve("stock_location")
        const inventoryService = container.resolve("inventory")
        const productService = container.resolve("product")
        const pubKeyService = container.resolve("api_key")
        const linkService = container.resolve("remoteLink")

        const [channel] = await channelService.createSalesChannels([
          { name: "PK Sales Channel" },
        ])

        const product = await productService.createProducts({
          status: ProductStatus.PUBLISHED,
          title: "inventory product",
          options: [{ title: "size", values: ["large"] }],
          variants: [
            {
              title: "inv variant",
              options: { size: "large" },
            },
          ],
        })

        const [variant] = product.variants

        const [inventoryItem] = await inventoryService.createInventoryItems([
          { sku: "inv-sku" },
        ])

        const [location] = await locationService.createStockLocations([
          { name: "Warehouse" },
        ])

        await inventoryService.createInventoryLevels([
          {
            location_id: location.id,
            inventory_item_id: inventoryItem.id,
            stocked_quantity: 10,
          },
        ])

        const [pk] = await pubKeyService.createApiKeys([
          {
            title: "Variant PK",
            type: ApiKeyType.PUBLISHABLE,
            created_by: "test",
          },
        ])

        await linkService.create([
          {
            product: { product_id: product.id },
            sales_channel: { sales_channel_id: channel.id },
          },
          {
            sales_channel: { sales_channel_id: channel.id },
            stock_location: { stock_location_id: location.id },
          },
          {
            product: { variant_id: variant.id },
            inventory: { inventory_item_id: inventoryItem.id },
          },
          {
            api_key: { publishable_key_id: pk.id },
            sales_channel: { sales_channel_id: channel.id },
          },
        ])

        const response = await api.get(
          `/store/product-variants?fields=+inventory_quantity`,
          {
            headers: {
              "x-publishable-api-key": pk.token,
            },
          }
        )

        expect(response.status).toEqual(200)
        expect(response.data.variants).toEqual([
          expect.objectContaining({
            id: variant.id,
            inventory_quantity: 10,
          }),
        ])
      })
}
