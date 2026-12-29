import {readFileSync} from "node:fs"
import {randomUUID} from "node:crypto"
import {describe,beforeEach} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// Two bodies in the pinned spec are left out: the it.each total-operator table closes with ")"
// rather than "})" at its declaration indent, and two bodies carry TypeScript casts or
// parameter annotations. None of them survive a JavaScript suite or the source check.

// The original spec gave every describe its own beforeEach. The ported bodies sit in one
// describe, so the runner picks the fixture for the group the test came from by its title.
const READ = new Set([
  "should search orders by display_id",
  "should search orders by shipping address",
  "should return the same total using default list fields",
  "should return the same total using minimal list fields",
  "should return the same total when requesting item fields",
  "should return the same total when requesting shipping fields",
  "should return the same total when using mixed list fields",
  "should return the same total when using + / - field modifiers",
  "should return the same total when ordering results",
  "should return the same total when requesting minimal detail fields",
  "should return the same total when requesting item detail fields",
  "should return the same total when requesting shipping detail fields",
  "should return the same total when using + / - field modifiers on detail",
  "should search orders by billing address",
  "should return shipping_address when pagination included",
  "should return billing_address when pagination included",
  "should return specific address fields when pagination included",
  "should expand the shipping option of a shipping method through the read-only link",
])
const UPDATE = new Set([
  "should update shipping address on an order (by creating a new Address record)",
  "should fail to update shipping address if country code has been changed",
  "should update billing address on an order (by creating a new Address record)",
  "should fail to update billing address if country code has been changed",
  "should update orders email and shipping address and create 2 change records",
  "should fail to update email if it is invalid",
])
const CANCEL = new Set([
  "should successfully cancel an order and its authorized but not captured payments",
  "should successfully cancel an order with a captured payment",
  "should successfully cancel an order with a partially captured payment",
])
const OPTIONS = new Set([
  "should return the shipping options applicable for the order",
])

const EMAIL = "tony@stark-industries.com"
const SHIP = {address_1:"test address 1", address_2:"test address 2", city:"ny",
  country_code:"us", province:"ny", postal_code:"94016"}
const BILL = {address_1:"test billing address 1", address_2:"test billing address 2", city:"ny",
  country_code:"us", province:"ny", postal_code:"94016"}

for (const {api,name,adminHeaders} of directories()) {
  const market = name==="market"
  const fixture = JSON.parse(readFileSync(process.env.FIXTURE))
  const storeHeaders = {headers: market ? {Authorization:"Bearer alice"}
    : {"x-publishable-api-key":fixture.key}}
  const channel = market ? "retail" : fixture.retail
  const admin = async (path,body) => (await api.post("/admin/"+path,body,adminHeaders)).data
  const see = async (path) => (await api.get(path,adminHeaders)).data
  let serial = 0

  // The original seeder links a variant to its inventory item and a sales channel to its
  // location through the Medusa link service. Both servers get the same links from the product
  // create body and the location channel attach call, so no module container is needed.
  async function seed({shipping=true, requiresShipping=true, fields=null}={}) {
    const tag = ++serial
    const region = (await admin("regions", market
      ? {name:"Order region "+tag, currency_code:"usd"}
      : {name:"Order region "+tag, currency_code:"usd",
        payment_providers:["pp_system_default"]})).region
    if (market) await admin("regions/"+region.id, {payment_providers:["pp_system_default"]})
    const stockLocation = (await admin("stock-locations",
      {name:"test location "+tag, ...(market?{country:"us"}:{})})).stock_location
    await admin("stock-locations/"+stockLocation.id+"/sales-channels", {add:[channel]})
    const inventoryItem = (await admin("inventory-items", market
      ? {sku:"test-variant-"+tag}
      : {sku:"test-variant-"+tag, requires_shipping:requiresShipping})).inventory_item
    await admin("inventory-items/"+inventoryItem.id+"/location-levels", market
      ? {id:"parity-order-level-"+tag, location:stockLocation.id, available:10, reserved:0}
      : {location_id:stockLocation.id, stocked_quantity:10})
    // Market draws a reservation from the item balance rather than from the location level.
    if (market) await admin("inventory-items/"+inventoryItem.id, {stock:10})
    const shippingProfile = (await admin("shipping-profiles",
      {name:"test-"+stockLocation.id, type:"default"})).shipping_profile
    const product = (await admin("products", {
      title:"Test fixture "+shippingProfile.id,
      status:"published",
      sales_channels:[{id:channel}],
      ...(!market && shipping ? {shipping_profile_id:shippingProfile.id} : {}),
      options:[{title:"size",values:["large","small"]},{title:"color",values:["green"]}],
      variants:[{title:"Test variant", sku:"test-variant-"+tag,
        inventory_items:[{inventory_item_id:inventoryItem.id, required_quantity:1}],
        prices:[{currency_code:"usd", amount:100}],
        options:{size:"large", color:"green"}}],
    })).product
    const zone = await serviceZone(stockLocation, shippingProfile, ["us"])
    const shippingOption = (await shippingOption(zone, shippingProfile)).shipping_option
    await admin("stock-locations/"+stockLocation.id+"/fulfillment-providers",
      {add:["manual_test-provider"]})

    const cart = (await api.post("/store/carts", {
      currency_code:"usd", email:EMAIL, region_id:region.id, sales_channel_id:channel,
      items:[{quantity:1, variant_id:product.variants[0].id}],
      ...(market ? {} : {shipping_address:SHIP, billing_address:BILL}),
    }, storeHeaders)).data.cart
    if (shipping && !market) {
      const options = (await api.get("/store/shipping-options?cart_id="+cart.id,
        storeHeaders)).data.shipping_options
      await api.post("/store/carts/"+cart.id+"/shipping-methods",
        {option_id:options[0].id}, storeHeaders)
    }
    let headers = storeHeaders
    if (market) {
      // Market prices an open cart through the quote endpoint and needs the version that quote
      // returned, plus a command key, before it will complete the order.
      const quoted = (await api.post("/store/carts/"+cart.id+"/quote",
        {country:"us", address:SHIP.address_1, email:EMAIL, coupon:""}, storeHeaders)).data.cart
      headers = {headers:{...storeHeaders.headers, "If-Match":'"'+quoted.cart.version+'"',
        "Idempotency-Key":randomUUID(), Prefer:"return=representation"}}
    }
    const collection = (await api.post("/store/payment-collections",
      {cart_id:cart.id}, storeHeaders)).data.payment_collection
    await api.post("/store/payment-collections/"+collection.id+"/payment-sessions",
      {provider_id:"pp_system_default"}, storeHeaders)
    const completed = await api.post("/store/carts/"+cart.id+"/complete", {}, headers)
    // The original detail request selects the extra members that group reads. Market rejects
    // unknown query parameters, so it reads the plain detail record.
    const detail = await see("/admin/orders/"+completed.data.order.id+
      (fields && !market ? "?"+fields : ""))
    return {order:detail.order, seeder:{order:detail.order, shippingOption, product, region,
      salesChannel:{id:channel}, stockLocation, inventoryItem, shippingProfile}}
  }

  // A zone is created the same way on both servers, so the port keeps the original request
  // order: a fulfillment set on the location, one service zone on the set, then the option.
  async function serviceZone(stockLocation, shippingProfile, countries) {
    // Market answers this route only to the exact list query it declares.
    const sets = (await api.post("/admin/stock-locations/"+stockLocation.id+
      "/fulfillment-sets?fields="+(market ? "id,*fulfillment_sets" : "*fulfillment_sets"),
      {name:"Zone-"+shippingProfile.id, type:"test-type"}, adminHeaders))
      .data.stock_location.fulfillment_sets
    const id = "parity-order-zone-"+serial
    const reply = await admin("fulfillment-sets/"+sets[0].id+"/service-zones", market
      ? {id, name:"Zone-"+shippingProfile.id, country:countries[0]}
      : {name:"Zone-"+shippingProfile.id,
        geo_zones:countries.map(code => ({type:"country", country_code:code}))})
    // Market answers the zone create with the zone, Medusa with the parent fulfillment set.
    return market ? {setId:reply.service_zone.fulfillment_set_id, id, ...reply.service_zone}
      : {setId:sets[0].id, id:reply.fulfillment_set.service_zones[0].id,
        set:reply.fulfillment_set}
  }

  // createShippingOptionSeeder is plain Admin HTTP calls. Market stores one country and one
  // price per option and has no shipping profile member, so it gets its own request body.
  function shippingOption(zone, shippingProfile, country="us") {
    return admin("shipping-options", market
      ? {id:"parity-order-so-"+serial, name:"Test shipping option "+zone.setId, country,
        currency:"usd", amount:1000}
      : {name:"Test shipping option "+zone.setId, service_zone_id:zone.id,
        shipping_profile_id:shippingProfile.id, provider_id:"manual_test-provider",
        price_type:"flat", type:{label:"Test type", description:"Test description",
          code:"test-code"}, prices:[{currency_code:"usd", amount:1000}], rules:[]})
  }

  async function shippingOptionSeeder(countries) {
    const stockLocation = (await admin("stock-locations",
      {name:"zone location "+(++serial), ...(market?{country:countries[0]}:{})})).stock_location
    await admin("stock-locations/"+stockLocation.id+"/sales-channels", {add:[channel]})
    const shippingProfile = (await admin("shipping-profiles",
      {name:"zone profile "+serial, type:"default"})).shipping_profile
    const zone = await serviceZone(stockLocation, shippingProfile, countries)
    await admin("stock-locations/"+stockLocation.id+"/fulfillment-providers",
      {add:["manual_test-provider"]})
    const {shipping_option} = await shippingOption(zone, shippingProfile,
      countries.includes("us") ? "us" : countries[0])
    return shipping_option
  }

  const order = {}
  const seeder = {shippingOption:{}}
  const so1 = {}, so2 = {}, so3 = {}

  const getDetailTotal = async (query) =>
    (await api.get("/admin/orders/"+order.id+(query ? "?"+query : ""), adminHeaders))
      .data.order.total
  const getListTotal = async (query) => {
    const listed = (await api.get("/admin/orders?"+query, adminHeaders)).data.orders
      .find((row) => row.id === order.id)
    if (!listed) throw new Error("the seeded order is missing from the list page")
    return listed.total
  }

  // Market resolves the shipping rate a store configures by its rate id, so that row joins the
  // shipping option table once and stands in for the option the order was placed with.
  if (market) await admin("shipping-options",
    {id:"ground", name:"Store ground", country:"us", currency:"usd", amount:300})

  // The read cases only look at one order, so a single seeded order stands for the whole group.
  // Recreating it per case would put several orders in the list those cases count.
  const seeded = await seed()
  Object.assign(order, seeded.order)
  Object.assign(seeder, seeded.seeder)

  describe(name+" Admin orders", () => {
    beforeEach(async (test) => {
      const title = test?.name
      if (READ.has(title)) return
      if (OPTIONS.has(title)) {
        Object.assign(so1, await shippingOptionSeeder(["us"]))
        Object.assign(so2, await shippingOptionSeeder(["us","ca"]))
        Object.assign(so3, await shippingOptionSeeder(["de"]))
      }
      const fresh = await seed(CANCEL.has(title)
        ? {shipping:false, requiresShipping:false}
        : UPDATE.has(title)
          ? {fields:"fields=+email,+customer_id"}
          : {})
      Object.assign(order, fresh.order)
      Object.assign(seeder, fresh.seeder)
    })
    cases({api, adminHeaders, order, seeder, so1, so2, so3, getDetailTotal, getListTotal})
  })
}
