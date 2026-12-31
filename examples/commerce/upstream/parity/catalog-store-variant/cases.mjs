import {beforeEach} from "node:test"
import {expect} from "expect"

// Upstream product-variant/store/product-variant.spec.ts (Medusa 2.25.6, 099ee0fc6e): the eight
// store declarations copied byte-exact from the ranges pinned in ranges.json. Upstream seeds each group
// from a describe level beforeEach and restores a database snapshot between cases, so both bodies move
// into the single hook below, whose union only ever widens the publishable key scope the pinned cases
// assert. The inventory case seeds itself through the module services, so the hook skips it exactly as
// the upstream file does, and run.test.mjs purges the rows each case created.
export function cases({api,adminHeaders,storeHeaders,getContainer,boot}) {
  const ProductStatus = {PUBLISHED: "published"}
  let product1
  let product2
  let variant1
  let variant2
  let salesChannel1
  let salesChannel2
  let store
  let region
  let shippingProfile
  let publishableKey
  let booted
  const inventoryCase =
    "returns inventory quantity scoped to publishable key sales channel"
  const getProductFixture = (
    overrides
  ) => ({
    title: "Test fixture",
    description: "test-product-description",
    status: "draft",
    // BREAKING: Images input changed from string[] to {url: string}[]
    images: [{ url: "test-image.png" }, { url: "test-image-2.png" }],
    // BREAKING: Options input changed from {title: string}[] to {title: string, values: string[]}[]
    options: [
      { title: "size", values: ["large", "small"] },
      { title: "color", values: ["green"] },
    ],
    variants: [
      {
        title: "Test variant",
        prices: [
          {
            currency_code: "usd",
            amount: 100,
          },
          {
            currency_code: "eur",
            amount: 45,
          },
          {
            currency_code: "dkk",
            amount: 30,
          },
        ],
        // BREAKING: Options input changed from {value: string}[] to {[optionTitle]: optionValue} map
        options: {
          size: "large",
          color: "green",
        },
      },
    ],
    ...(overrides ?? {}),
  })
    const createProduct = async (payload) => {
      const response = await api.post(
        "/admin/products?fields=*variants",
        payload,
        adminHeaders
      )

      return [response.data.product, response.data.product.variants || []]
    }

    const createSalesChannel = async (
      data,
      productIds = []
    ) => {
      const response = await api.post(
        "/admin/sales-channels",
        data,
        adminHeaders
      )

      const salesChannel = response.data.sales_channel

      if (productIds?.length) {
        await api.post(
          `/admin/sales-channels/${salesChannel.id}/products`,
          { add: productIds },
          adminHeaders
        )
      }

      return salesChannel
    }
  beforeEach(async ({name}) => {
    if (name === inventoryCase) return
    if (!booted) booted = await boot()
    ;({store,region,shippingProfile,publishableKey} = booted)
            ;[product1, [variant1]] = await createProduct(
              getProductFixture({
                title: "Variant product 1",
                status: ProductStatus.PUBLISHED,
                shipping_profile_id: shippingProfile.id,
              })
            )
            ;[product2, [variant2]] = await createProduct(
              getProductFixture({
                title: "Variant product 2",
                status: ProductStatus.PUBLISHED,
                shipping_profile_id: shippingProfile.id,
              })
            )
    
            salesChannel1 = await createSalesChannel(
              { name: "sales channel one" },
              [product1.id]
            )
    
            salesChannel2 = await createSalesChannel(
              { name: "sales channel two" },
              [product2.id]
            )
    
            await api.post(
              `/admin/stores/${store.id}`,
              { default_sales_channel_id: salesChannel1.id },
              adminHeaders
            )
            await api.post(
              `/admin/api-keys/${publishableKey.id}/sales-channels`,
              { add: [salesChannel1.id] },
              adminHeaders
            )
  })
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
