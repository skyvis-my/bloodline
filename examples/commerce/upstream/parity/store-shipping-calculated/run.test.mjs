import {describe,beforeEach,after} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The original suite runs against the two providers that integration-tests/http/medusa-config.js
// registers: manual_test-provider and the calculated one, which prices an option at
// sum(item quantities) * 1.5. start-medusa.sh only installs them under MARKET_SHIPPING_SUITE=1
// and upstream/locations/providers.sql, which grants Market the same provider rows, is only
// applied in the providers mode, so neither server has a calculated provider in parity mode yet.
// Market also prices shipping from one configured delivery option through a flat country fee
// (admin/shipping/shipping.blood), so per-option provider pricing has no Market record to read.
// Four blocks stay unported because they inspect the process: the listShippingOptionsForCartWithPricing-
// Workflow spy needs a container and Jest, and the three setCalculatedShippingPricingContext blocks
// need workflow hooks that no admin or store request can install.
const CALCULATED_PROVIDER_ID = "manual-calculated_test-provider-calculated"
const FLAT_PROVIDER_ID = "manual_test-provider"
const ProductStatus = {PUBLISHED: "published"}

for (const {api,name,adminHeaders} of directories()) {
  const market = name === "market"
  const region = {}
  const regionTwo = {}
  const salesChannel = {}
  const stockLocation = {}
  const shippingProfile = {}
  const fulfillmentSet = {}
  const product = {}
  const cart = {}
  const shippingOptionCalculated = {}
  const shippingOptionFlat = {}
  const shippingProfileB = {}
  const stockLocationB = {}
  const fulfillmentSetB = {}
  const productB = {}
  const shippingOptionCalculatedB = {}
  // cases() captures this object before the first beforeEach, so the key is written into it.
  const storeHeaders = {headers: market ? {Authorization: "Bearer alice"} : {}}

  const write = async (method,route,body) => (await api[method](route,body,adminHeaders)
    .catch(() => ({data: {}}))).data
  const fill = (target,value) => {
    for (const key of Object.keys(target)) delete target[key]
    return Object.assign(target,value ?? {})
  }

  // The original rebuilds the whole storefront in beforeAll and rewinds it with
  // dbUtils.snapshot() after every test. Nothing rewinds here, so the graph is built
  // once and only the cart, which each block creates for itself, is replaced.
  async function graph() {
    if (!region.id) fill(region,(await write("post","/admin/regions",
      {name:"US",currency_code:"usd",countries:["US"]})).region)
    if (!regionTwo.id) fill(regionTwo,(await write("post","/admin/regions",
      {name:"Test region two",currency_code:"dkk",countries:["DK"],
        is_tax_inclusive:true})).region)
    if (!shippingProfile.id) fill(shippingProfile,(await write("post","/admin/shipping-profiles",
      {name:"Test",type:"default"})).shipping_profile)
    if (!salesChannel.id) {
      const created = await write("post","/admin/sales-channels",market
        ? {name:"first channel",id:"store-shipping-calculated",kind:"retail",currency:"usd"}
        : {name:"first channel",description:"channel"})
      // Market answers with channel, Medusa with sales_channel.
      fill(salesChannel,created.sales_channel ?? created.channel ??
        (await write("get","/admin/sales-channels",undefined)).sales_channels?.[0])
    }
    if (!product.id) fill(product,(await write("post","/admin/products",{
      title:"Test fixture",
      shipping_profile_id:shippingProfile.id,
      status:ProductStatus.PUBLISHED,
      sales_channels:[{id:salesChannel.id}],
      options:[{title:"size",values:["large","small"]},{title:"color",values:["green"]}],
      variants:[{title:"Test variant",manage_inventory:false,
        prices:[{currency_code:"usd",amount:100},{currency_code:"dkk",amount:100}],
        options:{size:"large",color:"green"}}],
    })).product)
    if (!stockLocation.id) fill(stockLocation,(await write("post","/admin/stock-locations",
      {name:"test location"})).stock_location)
    await write("post",`/admin/stock-locations/${stockLocation.id}/sales-channels`,
      {add:[salesChannel.id]})
    if (!fulfillmentSet.id) {
      const sets = (await write("post",`/admin/stock-locations/${stockLocation.id}/fulfillment-sets` +
        "?fields=*fulfillment_sets",{name:`Test-${shippingProfile.id}`,type:"test-type"}))
        .stock_location?.fulfillment_sets
      fill(fulfillmentSet,(await write("post",`/admin/fulfillment-sets/${sets?.[0]?.id}/service-zones`,
        {name:`Test-${shippingProfile.id}`,geo_zones:[{type:"country",country_code:"us"},
          {type:"country",country_code:"dk"}]})).fulfillment_set)
    }
    await write("post",`/admin/stock-locations/${stockLocation.id}/fulfillment-providers`,
      {add:[FLAT_PROVIDER_ID,CALCULATED_PROVIDER_ID]})
    const serviceZoneId = fulfillmentSet.service_zones?.[0]?.id
    if (!shippingOptionCalculated.id) fill(shippingOptionCalculated,(await write("post",
      "/admin/shipping-options",{
        name:"Calculated shipping option",
        service_zone_id:serviceZoneId,
        shipping_profile_id:shippingProfile.id,
        provider_id:CALCULATED_PROVIDER_ID,
        price_type:"calculated",
        type:{label:"Test type",description:"Test description",code:"test-code"},
        prices:[],
        rules:[],
      })).shipping_option)
    if (!shippingOptionFlat.id) fill(shippingOptionFlat,(await write("post","/admin/shipping-options",{
      name:"Flat rate shipping option",
      service_zone_id:serviceZoneId,
      shipping_profile_id:shippingProfile.id,
      provider_id:FLAT_PROVIDER_ID,
      price_type:"flat",
      type:{label:"Test type",description:"Test description",code:"test-code"},
      prices:[{currency_code:"usd",amount:1000},{region_id:region.id,amount:1100},
        {region_id:region.id,amount:0,rules:[{operator:"gt",attribute:"item_total",value:2000}]},
        {region_id:regionTwo.id,amount:500}],
      rules:[],
    })).shipping_option)
    if (!market && !storeHeaders.headers["x-publishable-api-key"]) {
      const key = (await write("post","/admin/api-keys",
        {title:"Calculated shipping store",type:"publishable"})).api_key
      if (key) await write("post",`/admin/api-keys/${key.id}/sales-channels`,
        {add:[salesChannel.id]})
      if (key) storeHeaders.headers["x-publishable-api-key"] = key.token
    }
  }

  // The second profile only feeds the multi-profile blocks, which assert that each
  // calculated option is priced from its own location's items.
  async function graphB() {
    if (!shippingProfileB.id) fill(shippingProfileB,(await write("post","/admin/shipping-profiles",
      {name:"Profile B",type:"default"})).shipping_profile)
    if (!productB.id) fill(productB,(await write("post","/admin/products",{
      title:"Test fixture B",
      shipping_profile_id:shippingProfileB.id,
      status:ProductStatus.PUBLISHED,
      sales_channels:[{id:salesChannel.id}],
      options:[{title:"size",values:["large"]}],
      variants:[{title:"Variant B",manage_inventory:false,
        prices:[{currency_code:"usd",amount:100}],options:{size:"large"}}],
    })).product)
    if (!stockLocationB.id) fill(stockLocationB,(await write("post","/admin/stock-locations",
      {name:"test location B"})).stock_location)
    await write("post",`/admin/stock-locations/${stockLocationB.id}/sales-channels`,
      {add:[salesChannel.id]})
    if (!fulfillmentSetB.id) {
      const sets = (await write("post",`/admin/stock-locations/${stockLocationB.id}/fulfillment-sets` +
        "?fields=*fulfillment_sets",{name:`Test B-${shippingProfileB.id}`,type:"test-type"}))
        .stock_location?.fulfillment_sets
      fill(fulfillmentSetB,(await write("post",`/admin/fulfillment-sets/${sets?.[0]?.id}/service-zones`,
        {name:`Test B-${shippingProfileB.id}`,geo_zones:[{type:"country",country_code:"us"}]}))
        .fulfillment_set)
    }
    await write("post",`/admin/stock-locations/${stockLocationB.id}/fulfillment-providers`,
      {add:[CALCULATED_PROVIDER_ID]})
    if (!shippingOptionCalculatedB.id) fill(shippingOptionCalculatedB,(await write("post",
      "/admin/shipping-options",{
        name:"Calculated shipping option B",
        service_zone_id:fulfillmentSetB.service_zones?.[0]?.id,
        shipping_profile_id:shippingProfileB.id,
        provider_id:CALCULATED_PROVIDER_ID,
        price_type:"calculated",
        type:{label:"Test type",description:"Test description",code:"test-code"},
        prices:[],
        rules:[],
      })).shipping_option)
  }

  // Market only prices a cart's delivery through the quote step, which the original
  // requests never send because its workflows recompute the totals on their own.
  const priced = new Set()
  async function quote(id) {
    if (!market || !id) return
    priced.add(id)
    await api.post("/store/carts/"+id+"/quote",{email:"test@admin.com",
      address:"1 Main St",country:"us",coupon:""},storeHeaders).catch(() => {})
  }
  if (market) api.interceptors.request.use(async (config) => {
    const path = (config.url ?? "").split("?")[0]
    const inCart = path.match(/^\/store\/carts\/([^/]+)\/(shipping-methods|line-items)$/)?.[1]
    if (inCart && (path.endsWith("/shipping-methods") || !priced.has(inCart))) await quote(inCart)
    if (path.match(/^\/store\/shipping-options\/[^/]+\/calculate$/) || path.endsWith("/line-items")) {
      const body = typeof config.data === "string" ? JSON.parse(config.data) : config.data
      const fromBody = body?.cart_id ?? path.match(/^\/store\/carts\/([^/]+)\//)?.[1]
      if (fromBody) await quote(fromBody)
    }
    return config
  })

  // The 100 percent shipping promotion the fifth block files is automatic and outlives
  // the test that the snapshot rewound, so it is dropped between blocks and on the way out.
  async function clear() {
    const {data} = await api.get("/admin/promotions?code=FREE_SHIPPING",adminHeaders)
      .catch(() => ({data: {}}))
    for (const row of data.promotions ?? [])
      await api.delete("/admin/promotions/"+row.id,adminHeaders).catch(() => {})
  }

  describe(name+" Store: Shipping Option API calculated rates",() => {
    beforeEach(async () => {
      await graph()
      await graphB()
      await clear()
    })
    after(clear)
    cases({api,adminHeaders,storeHeaders,region,regionTwo,salesChannel,product,productB,
      shippingOptionFlat,shippingOptionCalculated,shippingOptionCalculatedB,cart})
  })
}
