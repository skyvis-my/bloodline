import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {before, beforeEach, describe, it} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./cases.mjs"

const [{api, adminHeaders, storeHeaders: storeHeadersWithCustomer}] = directories()
const shippingProviderId = "manual_manual"
const email = "tony@stark-industries.com"
const admin = async (path, body) => (await api.post("/admin/" + path, body, adminHeaders)).data
const store = async (path, body, config = storeHeadersWithCustomer) =>
  (await api.post("/store/" + path, body, config)).data

describe("native Store order returns", () => {
  const shippingProfile = {}
  const fulfillmentSet = {}
  const location = {}
  const order = {}
  const item = {}
  const returnShippingOption = {}
  let variantId

  before(async () => {
    Object.assign(shippingProfile,
      (await admin("shipping-profiles", {name: "Store return fixture", type: "default"})).shipping_profile)
    Object.assign(location, (await admin("stock-locations", {name: "Store return location", address:{address_1:"1 Main St",country_code:"us"}})).stock_location)
    const {stock_location: linked} = await admin("stock-locations/" + location.id + "/fulfillment-sets",
      {name: "Store return fulfillment", type: "shipping"})
    const setId = linked.fulfillment_sets[0].id
    Object.assign(fulfillmentSet, (await admin("fulfillment-sets/" + setId + "/service-zones",
      {name: "Store return zone", geo_zones: [{type: "country", country_code: "us"}]})).fulfillment_set)
    await admin("stock-locations/" + location.id + "/fulfillment-providers", {add: [shippingProviderId]})
    Object.assign(returnShippingOption, (await admin("shipping-options", {
      name: "Return shipping",
      service_zone_id: fulfillmentSet.service_zones[0].id,
      shipping_profile_id: shippingProfile.id,
      provider_id: shippingProviderId,
      price_type: "flat",
      type: {label: "Test type", description: "Test description", code: "test-code"},
      prices: [{currency_code: "usd", amount: 15}],
      rules: [{operator: "eq", attribute: "is_return", value: "true"}]
    })).shipping_option)
    const id = "returns-" + randomUUID()
    const {product} = await admin("products", {id, title: "Store return fixture", unit_price: 1200, stock: 6})
    assert.equal(product.id, id)
    variantId = "variant_" + product.id
  })

  // Each pinned case starts with its own unfulfilled order.
  beforeEach(async () => {
    const {cart} = await store("carts", {region_id: "reg_us", email, items: [{variant_id: variantId, quantity: 1}]})
    const path = "carts/" + cart.id
    const {cart: quote} = await store(path + "/quote", {email, address: "1 Main St", country: "us", coupon: ""})
    const {payment_collection: collection} = await store("payment-collections", {cart_id: cart.id})
    await store("payment-collections/" + collection.id + "/payment-sessions", {provider_id: "pp_system_default"})
    const completed = await store(path + "/complete", {}, {headers: {
      ...storeHeadersWithCustomer.headers,
      "If-Match": '"' + quote.version + '"',
      "Idempotency-Key": randomUUID(),
      Prefer: "return=representation"
    }})
    const {data} = await api.get("/admin/orders/" + completed.order.id, adminHeaders)
    Object.assign(order, data.order)
    Object.assign(item, order.items[0])
  })

  cases({api, adminHeaders, order, shippingProfile, fulfillmentSet, location, item,
    returnShippingOption, storeHeadersWithCustomer, shippingProviderId})

  it("rolls back a rejected shipping choice and exposes only the accepted return to Admin", async () => {
    const payload = {order_id:order.id, items:[{id:item.id, quantity:1, note:"Unopened"}]}
    const rejected = (body, status, config = storeHeadersWithCustomer) =>
      assert.rejects(store("returns",body,config), error => error.response?.status === status)
    await rejected(payload,409)
    await admin("orders/"+order.id+"/fulfillments",{location_id:location.id,items:[{id:item.id,quantity:1}]})
    await rejected(payload,404,{headers:{Authorization:"Bearer bob"}})
    await rejected({...payload,return_shipping:{option_id:"missing"}},404)
    await rejected({...payload,items:[{id:item.id,quantity:2}]},409)
    const {return:accepted} = await store("returns",payload)
    assert.equal(accepted.status,"requested")
    assert.deepEqual(accepted.shipping_methods,[])
    const {data} = await api.get("/admin/returns/"+accepted.id,adminHeaders)
    assert.equal(data.return.order_id,order.id)
    assert.equal(data.return.actions.length,1)
    assert.equal(data.return.actions[0].internal_note,"Unopened")
    await rejected(payload,409)
  })
})
