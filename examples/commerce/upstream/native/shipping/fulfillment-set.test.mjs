// Native Admin fulfillment-set RBAC contract suite: the two service-zone write declarations that
// no parity suite pins (the five lifecycle bodies in the sibling fulfillment-sets.spec.ts are
// already pinned by ../../parity/fulfillment-sets/ranges.json).
//
// Market only, like the rest of native/: the native directory of the currency fixture gives the
// Axios client at MARKET_BASE, the demo admin bearer and the Alice store identity. The original
// Jest RBAC setup (p01 roles, policies, role-policy links, two provisioned admin users) is replaced
// by seeding through Admin HTTP.
//
//   node --test examples/commerce/upstream/native/shipping/fulfillment-set.test.mjs
//
// Requires the native server, so sh examples/commerce/run.sh native contracts sets FIXTURE and
// MARKET_BASE. Without them the whole suite skips instead of trying to reach a server.
import {after, afterEach, before, describe} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./fulfillment-set-cases.mjs"

const absent = ["FIXTURE", "MARKET_BASE"].filter((name) => !process.env[name])
const skip = absent.length
  ? "requires the native market server: set " + absent.join(" and ") +
    ", e.g. via sh examples/commerce/run.sh native contracts"
  : false

const market = skip ? null : directories().filter(({name}) => name === "market")[0]
if (market) assert.ok(market.api, "the native market directory must expose an Axios client")

// The pinned bodies read the set id as a plain string inside a template literal, so the set has to
// exist before cases() closes over its id. That rules out a before() hook and puts the create at
// module scope; the hooks below then keep that one set zone-free for every case.
let fulfillmentSetId = ""
if (market) {
  const {data} = await market.api.post(
    "/admin/fulfillment-sets",
    {name: "Fulfillment Set", type: "shipping"},
    market.adminHeaders
  )
  fulfillmentSetId = data?.fulfillment_set?.id
  assert.ok(fulfillmentSetId, "native Admin must file a fulfillment set for the service zone cases")
}

describe("native Admin fulfillment set service zones with RBAC", {skip}, () => {
  const setPath = "/admin/fulfillment-sets/" + fulfillmentSetId
  const zones = setPath + "/service-zones"

  // Upstream posts this payload as an actor holding fulfillment_set:create only (expects 403) and
  // again as an actor holding fulfillment_set:update (expects 200 plus the zone on the set).
  const serviceZone = {
    name: "EU",
    geo_zones: [{ type: "country", country_code: "fr" }],
  }

  async function zonesOf() {
    const {data} = await market.api
      .get(setPath + "?fields=id,service_zones", market.adminHeaders)
      .catch(() => ({data: {}}))
    const row = data?.fulfillment_set ?? data
    return row?.service_zones ?? []
  }

  // Only the update actor may write, so a case that unexpectedly created a zone would leak into the
  // next one; the update case asserts an exact single-element list.
  async function clearZones() {
    for (const row of await zonesOf(fulfillmentSetId)) {
      await market.api
        .delete(zones + "/" + row.id, market.adminHeaders)
        .catch(() => ({data: {}}))
    }
  }

  before(async () => {
    const {status} = await market.api.get(setPath, market.adminHeaders)
    assert.equal(status, 200, "the seeded fulfillment set must be readable before every case")
    await clearZones()
    assert.deepEqual(await zonesOf(fulfillmentSetId), [], "the seeded set must start with no zones")
  })

  afterEach(clearZones)

  after(async () => {
    await market.api
      .delete(setPath, market.adminHeaders)
      .catch(() => ({data: {}}))
  })

  cases({
    api: market.api,
    fulfillmentSetId,
    serviceZone,
    // shop.p14_fulfillment_set_allowed in examples/commerce/native/admin/p14_shipping/
    // p14_sql_policy.sql resolves a per-operation grant, then falls back to the single admin flag
    // when no p01 role assignment exists. Native HTTP has no route to provision p01 roles, so the
    // create-only actor here is the denied identity the admin flag gives: Alice holds no admin
    // grant and the Admin guard answers 403, which is the status the pinned body expects but not
    // the same decision path as a fulfillment_set:update denial.
    creatorHeaders: market.storeHeaders,
    editorHeaders: market.adminHeaders,
  })
})
