// Native runner for the pinned Store shipping-quoting bodies (calculation-cases.mjs).
//
// Nothing here rewrites a pinned expectation. The runner only answers the free identifiers of the
// pinned bodies through the routes the native Blood server serves, so the bodies stay verbatim.
// The shared fixtures are opened at module load, the way cart.test.mjs does it, because cases()
// reads its arguments once; the cart is per body, so that one dep hands out the live id.
//
//   GET    /store/regions                                       usd region for the cart
//   POST   /admin/sales-channels and /admin/api-keys            scoped publishable key
//   POST   /admin/products                                      USD and EUR prices
//   POST   /admin/regions                                       region a cart may switch to
//   POST   /admin/shipping-profiles                             profile for the quoted option
//   POST   /admin/fulfillment-sets                              shipping set, no stock location link
//   POST   /admin/fulfillment-sets/{set}/service-zones          country "us" coverage
//   POST   /admin/shipping-options                              usd 1000, usd 0 above item_total 5000
//   POST   /store/carts                                         fresh cart per pinned body
//   DELETE /admin/shipping-options/{id}, /admin/shipping-option-types/{type},
//          /admin/fulfillment-sets/{set}, /admin/shipping-profiles/{id}, /admin/regions/{id}
//
// Run it with FIXTURE and MARKET_BASE pointed at the native server; without them the suite skips.
import {after, afterEach, beforeEach, describe, it} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./calculation-cases.mjs"

const site = `native-calculation-${process.env.NODE_TEST_ID ?? process.pid}`
const reason = "requires the native Blood server: set FIXTURE and MARKET_BASE, then run sh examples/commerce/run.sh native contracts"
const ready = process.env.FIXTURE && process.env.MARKET_BASE

// Upstream prices this option at 1000 cents with a rule-based 0 cent price above an item_total of
// 5000. Both are cents, which is the unit the native price rows carry, and the rule attribute and
// operator are inside the native allow list (item_total, gt).
const prices = [
  {currency_code: "usd", amount: 1000},
  {currency_code: "usd", amount: 0, rules: [{attribute: "item_total", operator: "gt", value: 5000}]},
]
const destination = {country_code: "us", address_1: "1 Main St", city: "Austin", postal_code: "78701"}

// Admin side of the quote: one option, priced in usd only, so that the bodies can raise its amount
// by adding lines and invalidate it by switching the cart to the eur region.
async function prepare() {
  const {api, adminHeaders, storeHeaders} = directories().find(row => row.name === "market")
  assert.ok(api, "The market directory is missing from the fixture")

  const regions = (await api.get("/store/regions", storeHeaders)).data.regions
  assert.ok(Array.isArray(regions) && regions.length, "the native server lists no regions")
  const region = regions.find(row => row.currency_code === "usd") ?? regions[0]

  const {data: {sales_channel: salesChannel}} = await api.post("/admin/sales-channels",
    {name: "Shipping calculation " + process.pid}, adminHeaders)
  assert.ok(salesChannel?.id)
  const {data: {api_key: key}} = await api.post("/admin/api-keys",
    {title: site, type: "publishable"}, adminHeaders)
  await api.post("/admin/api-keys/" + key.id + "/sales-channels", {add: [salesChannel.id]}, adminHeaders)
  const scoped = {headers: {...storeHeaders.headers, "x-publishable-api-key": key.id}}
  const {data: {product}} = await api.post("/admin/products", {
    title: site, status: "published", sales_channels: [{id: salesChannel.id}],
    options: [{title: "Size", values: ["S"]}],
    variants: [{title: "S", sku: site, options: {Size: "S"}, manage_inventory: false,
      prices: [{currency_code: "usd", amount: 100}, {currency_code: "eur", amount: 90}]}]
  }, adminHeaders)

  // Upstream names this region for its automatic_taxes flag. The native create takes no such
  // member, and the example quotes no tax until a cart asks for it, so the label carries it.
  const {data: {region: other}} = await api.post("/admin/regions",
    {name: "Calculation EUR", currency_code: "eur", countries: ["de"]}, adminHeaders)
  assert.ok(other?.id, "the native region create reply carries no region")

  const {data: {shipping_profile: profile}} = await api.post("/admin/shipping-profiles",
    {name: site, type: "default"}, adminHeaders)
  assert.ok(profile?.id, "the native shipping profile create reply carries no profile")

  const {data: {fulfillment_set: set}} = await api.post("/admin/fulfillment-sets",
    {id: site, name: site, type: "shipping"}, adminHeaders)
  assert.ok(set?.id, "the native fulfillment set create reply carries no set")
  const {data: {fulfillment_set: zoned}} = await api.post(`/admin/fulfillment-sets/${set.id}/service-zones`,
    {name: `${site} us`, geo_zones: [{type: "country", country_code: "us"}]}, adminHeaders)
  const zone = zoned.service_zones.at(-1)
  assert.ok(zone?.id, "the native service zone create reply carries no zone")

  // Upstream also files enabled_in_store and is_return rules on the option; the native option
  // rules accept country, currency and item_total only, so the option is filed without them.
  const {data: {shipping_option: shippingOption}} = await api.post("/admin/shipping-options", {
    name: `${site} ground`, service_zone_id: zone.id, shipping_profile_id: profile.id,
    provider_id: "manual_manual", price_type: "flat",
    type: {label: "Calculation", code: site}, prices,
  }, adminHeaders)
  assert.ok(shippingOption?.id, "the native shipping option create reply carries no option")

  const preferences = "/admin/price-preferences"
  const previous = (await api.get(preferences + "?attribute=currency_code&value=usd", adminHeaders))
    .data.price_preferences[0]
  const preference = (await api.post(previous ? preferences + "/" + previous.id : preferences,
    previous ? {is_tax_inclusive: true} : {attribute: "currency_code", value: "usd", is_tax_inclusive: true},
    adminHeaders)).data.price_preference
  return {api, adminHeaders, storeHeaders: scoped, region, product, salesChannel, noAutomaticRegion: other,
    preference, previous,
    profile, shippingOption}
}

// The native example exposes no store cart delete, so a run leaves its quote carts behind.
async function retire(fixture) {
  const {api, adminHeaders, profile, noAutomaticRegion, shippingOption} = fixture
  const drop = path => api.delete(path, {...adminHeaders, validateStatus: s => s === 200 || s === 404})
  const prefPath = "/admin/price-preferences/" + fixture.preference.id
  if (fixture.previous) await api.post(prefPath, {is_tax_inclusive: fixture.previous.is_tax_inclusive}, adminHeaders)
  else await drop(prefPath)
  await drop(`/admin/shipping-options/${shippingOption.id}`)
  if (shippingOption.type?.id) await drop(`/admin/shipping-option-types/${shippingOption.type.id}`)
  await drop(`/admin/fulfillment-sets/${site}`)
  await drop(`/admin/shipping-profiles/${profile.id}`)
  await drop(`/admin/regions/${noAutomaticRegion.id}`)
}

const fixture = ready ? await prepare() : null

describe("native store shipping option quoting", {skip: ready ? false : reason}, () => {
  if (!ready) return
  const {api, storeHeaders, region, product, salesChannel, noAutomaticRegion, shippingOption} = fixture
  // Upstream opens a cart in its beforeEach and every body mutates it, so the dep answers with the
  // cart of the body that is running instead of a snapshot taken when cases() ran.
  let opened
  const cart = {
    get id() {
      assert.ok(opened, "the runner has not opened a cart for this body")
      return opened.id
    },
  }

  beforeEach(async () => {
    const {data} = await api.post("/store/carts", {
      region_id: region.id, currency_code: region.currency_code, email: "quoting@example.test",
      shipping_address: destination, items: [{variant_id: product.variants[0].id, quantity: 1}],
    }, storeHeaders)
    assert.ok(data?.cart?.id, "the native cart create reply carries no cart")
    opened = data.cart
  })

  afterEach(() => {
    opened = null
  })

  after(() => retire(fixture))

  it("persists the new currency and removes the incompatible shipping selection", async () => {
    const path = "/store/carts/" + cart.id
    await api.post(path + "/shipping-methods", {option_id: shippingOption.id}, storeHeaders)
    await api.post(path, {region_id: noAutomaticRegion.id}, storeHeaders)
    const {data: {cart: changed}} = await api.get(path, storeHeaders)
    assert.equal(changed.region_id, noAutomaticRegion.id)
    assert.equal(changed.currency_code, "eur")
    assert.equal(changed.items[0].unit_price, 90)
    assert.deepEqual(changed.shipping_methods, [])
    assert.equal(changed.quote, null)
  })

  // The native example authenticates a shopper with one bearer identity, so the separate
  // customer-scoped header set upstream is the same store actor here.
  cases({api, cart, product, salesChannel, shippingOption, noAutomaticRegion,
    storeHeaders, storeHeadersWithCustomer: storeHeaders})
})
