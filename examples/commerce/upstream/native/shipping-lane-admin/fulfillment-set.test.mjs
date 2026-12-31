import {describe, before} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./fulfillment-set-cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// Native runner for the fulfillment-set slice: the Admin fulfillment-set and service-zone lane of
// fulfillment/admin/fulfillment-sets.spec.ts, Market only. Every body is byte-exact upstream text,
// so all adaptation lives here. Upstream mints the standing set through the fulfillment module
// service in beforeAll and restores it with dbUtils.snapshot(), because it has no HTTP create; both
// paired servers instead take it from the stock-location association route, which is what this
// runner does too, and that route files the set against the location country so the set has to stay
// typed as a fulfillment set and not a warehouse.
const [{api, adminHeaders}] = directories()

describe("native Admin fulfillment sets", () => {
  const fulfillmentSet1 = {}

  before(async () => {
    const address = {address_1: "1 Main Street", country_code: "dk"}
    const {data} = await api.post("/admin/stock-locations",
      {name: "Test location", address}, adminHeaders)
    const attached = await api.post(
      `/admin/stock-locations/${data.stock_location.id}/fulfillment-sets?fields=id,*fulfillment_sets`,
      {name: "Test fulfillment set", type: "shipping"}, adminHeaders)
    const minted = attached.data.stock_location?.fulfillment_sets?.at(0)
    assert.ok(minted?.id, "market refused the standing fulfillment set")
    Object.assign(fulfillmentSet1, minted)
  })

  // Each body creates its own location, set and zone and only the delete case consumes the
  // standing set above, so no reset is needed between cases.
  cases({api, adminHeaders, fulfillmentSet1})
})
