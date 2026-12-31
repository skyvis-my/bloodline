import {describe, before, beforeEach} from "node:test"
import {cases} from "./shipping-option-cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// Native runner for the shipping-option slice: the Admin shipping-option lane of
// shipping-option/admin/shipping-option.spec.ts, Market only. Every body is byte-exact upstream
// text, so all adaptation lives here. The fixtures are the ones parity/shipping-option/run.test.mjs
// files through the admin routes; the reference-server half of that loop is dropped because this
// folder never starts Medusa. Upstream seeds `manual_test-provider` onto one location only, so the
// provider-not-enabled rejections (C11, C17) stay reachable and a case that names a second provider
// still answers 400.
const [{api, adminHeaders}] = directories()

describe("native Admin shipping options", () => {
  const RuleOperator = {EQ: "eq", GT: "gt", GTE: "gte", LT: "lt", LTE: "lte", NE: "ne"}
  const shippingOptionRule = {operator: RuleOperator.EQ, attribute: "old_attr", value: "old value"}
  const shippingProfile = {}, fulfillmentSet = {}, region = {}, type = {}, location = {}, location2 = {}
  const seeded = new Set()

  before(async () => {
    Object.assign(shippingProfile, (await api.post("/admin/shipping-profiles",
      {name: "Test", type: "default"}, adminHeaders)).data.shipping_profile)
    Object.assign(location, (await api.post("/admin/stock-locations",
      {name: "Test location", address: {address_1: "1 Main Street", country_code: "us"}}, adminHeaders)
      ).data.stock_location)
    Object.assign(location, (await api.post(
      `/admin/stock-locations/${location.id}/fulfillment-sets?fields=id,*fulfillment_sets`,
      {name: "Test", type: "shipping"}, adminHeaders)).data.stock_location)
    Object.assign(location2, (await api.post("/admin/stock-locations",
      {name: "Test location 2"}, adminHeaders)).data.stock_location)
    await api.post(`/admin/stock-locations/${location.id}/fulfillment-providers`,
      {add: ["manual_test-provider"]}, adminHeaders)
    Object.assign(fulfillmentSet, (await api.post(
      `/admin/fulfillment-sets/${location.fulfillment_sets[0].id}/service-zones`,
      {name: "Test", geo_zones: [{type: "country", country_code: "us"}]}, adminHeaders)
      ).data.fulfillment_set)
    // The reference region is defined by its currency; market resolves region prices off the
    // currency alone, so the country list the paired suite skips stays skipped here too.
    Object.assign(region, (await api.post("/admin/regions",
      {name: "Test region", currency_code: "eur"}, adminHeaders)).data.region)
    Object.assign(type, (await api.post("/admin/shipping-option-types",
      {label: "Test", code: "test"}, adminHeaders)).data.shipping_option_type)
    const present = await api.get("/admin/shipping-options", adminHeaders)
    for (const option of present.data.shipping_options ?? []) seeded.add(option.id)
  })

  // Upstream resets the database for every case, so the options a case creates have to go
  // again to keep the list counts the bodies assert on.
  beforeEach(async () => {
    const {data} = await api.get("/admin/shipping-options", adminHeaders)
    for (const option of data.shipping_options ?? []) {
      if (seeded.has(option.id)) continue
      await api.delete(`/admin/shipping-options/${option.id}`, adminHeaders).catch(() => {})
    }
  })

  cases({api, adminHeaders, shippingProfile, fulfillmentSet, region, type,
    location, location2, shippingOptionRule, RuleOperator})
})
