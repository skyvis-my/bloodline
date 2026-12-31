import {randomUUID} from "node:crypto"
// Native runner for the pinned Admin return-shipping bodies (return-cases.mjs).
//
// All three bodies drive one contract: a draft return takes return items, selects a return shipping
// option priced in the order currency, and confirms. Market serves every step, so the seeding, the
// per-body fixture and the teardown all happen here over Admin HTTP:
//
//   POST   /admin/return-reasons                 the reason the bodies name on each return line
//   POST   /admin/stock-locations                the return destination (best effort)
//   POST   /admin/fulfillment-sets               + service-zones: the lane the option hangs on
//   POST   /admin/shipping-profiles              the profile the option requires
//   POST   /admin/shipping-options               the "Return shipping" option the bodies select
//   POST   /admin/returns                        draft return on a freshly delivered order
//   POST   /admin/returns/{id}/request-items      requested lines (+ reason_id, + quantity)
//   POST   /admin/returns/{id}/shipping-method    return shipping selection, priced in usd
//   POST   /admin/returns/{id}/request           confirm -> status "requested"
//   POST   /admin/returns/{id}/cancel             teardown for whatever a body left open
//
// Supply native concurrency headers and assert the unmodified HTTP response.
// Run it against the native server built by sh examples/commerce/run.sh native contracts, which
// exports FIXTURE and MARKET_BASE; without them the whole suite skips.
import {after, afterEach, before, describe} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {seedCatalog, seedOrder, shopper} from "../account/fixture.mjs"
import {cases} from "./return-cases.mjs"

const returns = "/admin/returns"
const reasons = "/admin/return-reasons"
const options = "/admin/shipping-options"
const profiles = "/admin/shipping-profiles"
const sets = "/admin/fulfillment-sets"
const locations = "/admin/stock-locations"
// A return is addressed by its id in every mutation lane; the create call has no id to version.
const lane = /^\/admin\/returns\/([^/?#]+)/
// manual_manual is the only fulfillment provider Market registers (native/admin/shipping/layouts.blood:57),
// as ./shipping-option.test.mjs uses it. The return shipping lane is priced by currency rather than by
// region because shop.admin_return_action_edit only resolves a price that carries no rules at all
// (native/admin/orders/31_return_actions.sql:110-116), and shipping_option_priced counts a region lane
// as one rule (native/admin/shipping/19_options.sql:279-287,325-327).
const currency = "usd"
const providerId = "manual_manual"
// shop.admin_return_action_edit stores the action amount as the option price times 100
// (native/admin/orders/31_return_actions.sql:120-124,203), so a price of 10 is the $10.00 that the
// pinned bodies read back as 1000, the same money Medusa reports for its 1000-cent option price.
const returnPrice = 10

const skip = process.env.FIXTURE && process.env.MARKET_BASE
  ? false
  : "requires the native Blood server: set FIXTURE and MARKET_BASE, then run sh examples/commerce/run.sh native contracts"

describe("native Admin returns and return shipping selection", {skip}, () => {
  const market = directories().find(entry => entry.name === "market")
  assert.ok(market, "The market directory is missing from the fixture")
  const {api, adminHeaders} = market

  const versions = new Map() // return id -> the version Market last reported for it
  const open = [] // returns this run left open, cancelled by afterEach
  let calls = 0

  function track(id, entry) {
    if (id && typeof entry?.version === "number") versions.set(id, entry.version)
  }

  async function send(path, body, config) {
    const headers = {...config?.headers}
    const id = path.match(lane)?.[1]
    headers["Idempotency-Key"] = `native-return-${++calls}`
    headers.Prefer = "return=representation"
    // Cancellation is the one return transition Market takes without a version.
    if (id && !path.endsWith("/cancel")) {
      const held = versions.get(id)
      if (held !== undefined) headers["If-Match"] = `"${held}"`
    }
    const reply = await api.post(path, body, {...config, headers})
    track(reply.data.return?.id, reply.data.return)
    return reply
  }

  const client = {post: (path, body, config) => send(path, body ?? {}, config)}

  let returnReason
  let returnShippingOption
  let location

  before(async () => {
    const {data: reason} = await api.post(reasons, {value: "return_shipping_test",
      label: "Return shipping test", description: "Seeded by native/shipping/return.test.mjs"},
    adminHeaders)
    returnReason = reason.return_reason
    assert.ok(returnReason?.id, "Market must file the return reason the bodies reference")

    // The return destination is optional on Market (a draft return opens without one), so a location
    // this build does not serve is recorded rather than fatal; the bodies never read the id back.
    const {data: place} = await api.post(locations, {name: "Return shipping location"}, adminHeaders)
      .catch(() => ({data: {}}))
    location = place.stock_location

    const {data: profiled} = await api.post(profiles, {name: "Return shipping", type: "default"},
      adminHeaders)
    const profile = profiled.shipping_profile
    const {data: filed} = await api.post(sets, {name: "Return shipping set", type: "shipping"},
      adminHeaders)
    const {data: zoned} = await api.post(`${sets}/${filed.fulfillment_set.id}/service-zones`,
      {name: "Return shipping zone", geo_zones: [{type: "country", country_code: "us"}]}, adminHeaders)
    const zone = zoned.fulfillment_set?.service_zones?.at(-1)
    assert.ok(profile?.id && zone?.id, "the return shipping option needs a profile and a service zone")

    const {data: made} = await api.post(options, {
      name: "Return shipping",
      service_zone_id: zone.id,
      shipping_profile_id: profile.id,
      provider_id: providerId,
      price_type: "flat",
      is_return: true,
      type: {label: "Return shipping", description: "Return shipping", code: "return-shipping"},
      data: {amount: returnPrice},
      prices: [{currency_code: currency, amount: returnPrice}],
      rules: [],
    }, adminHeaders)
    returnShippingOption = made.shipping_option
    assert.ok(returnShippingOption?.id, "Market must file the return shipping option the bodies select")
  })

  afterEach(async () => {
    // A body that confirmed its return leaves a requested change holding the order's returnable
    // quantity, and Market opens only one live return per order, so every next fixture needs these
    // gone. A return that already reached a terminal phase refuses the cancel, which is a clean exit.
    while (open.length) {
      const id = open.pop()
      await api.post(`${returns}/${id}/cancel`, undefined,
        {...adminHeaders, validateStatus: status => [200, 404, 409].includes(status)})
    }
  })

  after(async () => {
    const settled = status => [200, 404].includes(status)
    if (returnShippingOption?.id) {
      await api.delete(`${options}/${returnShippingOption.id}`, {...adminHeaders, validateStatus: settled})
    }
    if (returnReason?.id) {
      await api.delete(`${reasons}/${returnReason.id}`, {...adminHeaders, validateStatus: settled})
    }
  })

  async function provision() {
    // Two units, delivered, because the bodies request two of the single seeded line.
    const admin = async (path, body) => (await api.post("/admin/" + path, body, adminHeaders)).data
    const customer = await shopper(api, "alice@example.test", "alice")
    const catalog = await seedCatalog({api, admin, tag: randomUUID()})
    const {order: placed} = await seedOrder({api, admin, adminHeaders, catalog,
      email: customer.email, token: "alice", quantity: 2})
    const {items} = placed
    const path = "orders/" + placed.id + "/fulfillments"
    const {order} = await admin(path, {location_id: catalog.location.id,
      shipping_option_id: catalog.shippingOption.id, items: [{id: items[0].id, quantity: 2}]})
    const shipment = path + "/" + order.fulfillments[0].id
    await admin(shipment + "/shipments", {labels: []})
    await admin(shipment + "/mark-as-delivered", {})

    const {data} = await client.post(returns, {order_id: placed.id, description: "Test",
      ...(location?.id ? {location_id: location.id} : {})}, adminHeaders)
    const draft = data.return
    assert.ok(draft?.id, "Market must file a draft return on the delivered order")
    track(draft.id, draft)
    open.push(draft.id)
    return {order: {...placed, items}, returnId: draft.id, returnReason, returnShippingOption}
  }

  // The two seeds are read through getters because cases() runs while the before hook is still
  // pending: the module resolves them per body, once Market has actually filed them.
  cases({api: client, adminHeaders, provision,
    get returnReason() { return returnReason },
    get returnShippingOption() { return returnShippingOption }})
})
