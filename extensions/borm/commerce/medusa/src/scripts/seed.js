const { Modules, ContainerRegistrationKeys: Keys } = require("@medusajs/framework/utils")
const flow = require("@medusajs/medusa/core-flows")
const { writeFileSync } = require("node:fs")

exports.default = async function seed({ container }) {
  const run = async (workflow, input) => (await workflow(container).run({ input })).result
  if (process.env.MARKET_REGION_SUITE==="1") {
    const [admin]=await run(flow.createApiKeysWorkflow,{
      api_keys:[{title:"Disposable region suite",type:"secret",created_by:""}]
    })
    const [key]=await run(flow.createApiKeysWorkflow,{
      api_keys:[{title:"Region storefront",type:"publishable",created_by:""}]
    })
    writeFileSync(process.env.FIXTURE,JSON.stringify({admin:admin.token,key:key.token}))
    return
  }
  const link = container.resolve(Keys.LINK)
  const fulfillment = container.resolve(Modules.FULFILLMENT)
  const [store] = await container.resolve(Modules.STORE).listStores()
  const [channel] = await run(flow.createSalesChannelsWorkflow, {
    salesChannelsData: [{ name: "Tea shop" }]
  })
  const [warehouse] = await run(flow.createStockLocationsWorkflow, {
    locations: [{ name: "Warehouse", address: { city: "Boston", address_1: "1 Main St", country_code: "us" } }]
  })
  await run(flow.updateStoresWorkflow, {
    selector: { id: store.id },
    update: { default_sales_channel_id: channel.id, default_location_id: warehouse.id,
      supported_currencies: [{ currency_code: "usd", is_default: true }] }
  })
  const [region] = await run(flow.createRegionsWorkflow, { regions: [{
    name: "United States", currency_code: "usd", countries: ["us"],
    payment_providers: ["pp_system_default"]
  }] })
  await run(flow.createTaxRegionsWorkflow, [{ country_code: "us", provider_id: "tp_system" }])
  const [profile] = await fulfillment.listShippingProfiles({ type: "default" })
  const [shipping] = profile ? [profile] : await run(flow.createShippingProfilesWorkflow, {
    data: [{ name: "Standard", type: "default" }]
  })
  const set = await fulfillment.createFulfillmentSets({
    name: "Domestic", type: "shipping", service_zones: [{
      name: "US", geo_zones: [{ type: "country", country_code: "us" }]
    }]
  })
  for (const relation of [{ fulfillment_provider_id: "manual_manual" }, { fulfillment_set_id: set.id }]) {
    await link.create({
      [Modules.STOCK_LOCATION]: { stock_location_id: warehouse.id },
      [Modules.FULFILLMENT]: relation
    })
  }
  await run(flow.createShippingOptionsWorkflow, [{
    name: "Standard", price_type: "flat", provider_id: "manual_manual",
    service_zone_id: set.service_zones[0].id, shipping_profile_id: shipping.id,
    type: { label: "Standard", description: "Free domestic delivery", code: "standard" },
    prices: [{ currency_code: "usd", amount: 0 }, { region_id: region.id, amount: 0 }],
    rules: [{ attribute: "enabled_in_store", operator: "eq", value: "true" },
            { attribute: "is_return", operator: "eq", value: "false" }]
  }])
  await run(flow.linkSalesChannelsToStockLocationWorkflow, { id: warehouse.id, add: [channel.id] })
  const [key] = await run(flow.createApiKeysWorkflow, {
    api_keys: [{ title: "Guest", type: "publishable", created_by: "" }]
  })
  await run(flow.linkSalesChannelsToApiKeyWorkflow, { id: key.id, add: [channel.id] })
  await run(flow.createProductsWorkflow, {
    products: [["Tea", 12], ["Mug", 8]].map(([title, amount]) => ({
      title, handle: title.toLowerCase(), status: "published", shipping_profile_id: shipping.id,
      sales_channels: [{ id: channel.id }], options: [{ title: "Size", values: ["Regular"] }],
      variants: [{ title: "Regular", sku: title.toLowerCase(), manage_inventory: true,
        options: { Size: "Regular" }, prices: [{ currency_code: "usd", amount }] }]
    }))
  })
  const { data } = await container.resolve(Keys.QUERY).graph({ entity: "inventory_item", fields: ["id", "sku"] })
  await run(flow.createInventoryLevelsWorkflow, { inventory_levels: data.map(item => ({
    location_id: warehouse.id, inventory_item_id: item.id, stocked_quantity: item.sku === "tea" ? 1000 : 1
  })) })
  const fixture = { key: key.token, region: region.id }
  if (process.env.MARKET_FIXTURES) {
    const inputs = require(process.env.MARKET_FIXTURES)
    const products = container.resolve(Modules.PRODUCT)
    const [wholesale] = await run(flow.createSalesChannelsWorkflow, {
      salesChannelsData: [{name:"Wholesale"}]
    })
    fixture.location = warehouse.id
    fixture.profile = shipping.id
    fixture.retail = channel.id
    fixture.wholesale = wholesale.id
    fixture.tags = await products.createProductTags(inputs.values)
    fixture.types = await products.createProductTypes(inputs.values)
    fixture.type1 = fixture.types[0]
    fixture.products = await products.createProducts([
      { title: "test-product", handle: "test-product" },
      { title: "test-product1", handle: "test-product1" }
    ])
    const [admin] = await run(flow.createApiKeysWorkflow, {
      api_keys: [{ title: "Disposable contract tests", type: "secret", created_by: "" }]
    })
    fixture.admin = admin.token
    fixture.categories = {}
    for (const [key, {parent, ...input}] of Object.entries(inputs.categories)) {
      if (parent) input.parent_category_id = fixture.categories[parent].id
      fixture.categories[key] = await products.createProductCategories({
        ...input, handle: input.handle ?? input.name.replaceAll(" ", "-")
      })
    }
    fixture.collections = []
    for (const input of inputs.collections) {
      fixture.collections.push(await products.createProductCollections({ ...input, handle: input.title }))
    }
  }
  writeFileSync(process.env.FIXTURE, JSON.stringify(fixture))
}
