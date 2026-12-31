// Native runner for the pinned fulfillment-label body (label-cases.mjs).
//
//   node --test examples/commerce/upstream/native/shipping/label.test.mjs
//
// Requires the native market server, so sh examples/commerce/run.sh native contracts shipping label
// sets FIXTURE and MARKET_BASE. Without them the whole suite skips instead of reaching for a server.
//
// Nothing here rewrites a pinned expectation. The runner answers the free identifiers of the pinned
// body through the routes the native Blood server serves, and where the native reply names stored
// data differently from the upstream contract it re-reads that same stored data (see parcel).
//
//   GET    /store/regions                                  usd region the cart may check out in
//   GET    /store/products/tea/variants                    the seeded demo merchandise
//   POST   /store/carts                                    cart for the order to be shipped
//   POST   /store/carts/{id}/quote                         frozen total completion is checked against
//   POST   /store/payment-collections                      pending session for the same cart
//   POST   /store/payment-collections/{id}/payment-sessions
//   POST   /store/carts/{id}/complete                      the order, left in placed
//   POST   /admin/fulfillments                             the fulfillment the label rides on
//   GET    /admin/orders/{id}                              the fulfillment read back
//   POST   /admin/fulfillments/{id}/shipment               the pinned body's own call
//   POST   /admin/fulfillments/{id}/cancel                 cleanup for an unshipped fulfillment
import {after, before, describe} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./label-cases.mjs"

const absent = ["FIXTURE", "MARKET_BASE"].filter(name => !process.env[name])
const skip = absent.length
  ? "requires the native market server: set " + absent.join(" and ") +
    ", e.g. via sh examples/commerce/run.sh native contracts shipping label"
  : false

const market = skip ? null : directories().filter(({name}) => name === "market")[0]
if (market) assert.ok(market.api, "the native market directory must expose an Axios client")

// Both are seeded by native/seed.sql and are the pair that examples/commerce/native/admin/orders/
// fulfill.blood proves a shipment accepts. The pinned body only forwards them to the fixture helper,
// so the runner picks the ids the native database actually holds.
const providerId = "manual_manual"
const location = {id: "loc_demo"}
const GOODS = "tea"

// The native fulfillment document keeps parcel labels under shipments[].labels and drops the label
// ids from the projection (native/admin/orders/50_fulfill.sql:26-46 builds each parcel as
// (doc - 'label_ids') || {labels:[{tracking_number, tracking_url, label_url}]}) and it names the
// fulfillment.marked_shipped_by column "shipped_by". The upstream reply is a flat fulfillment with a
// top-level labels array carrying ids. The write composes every label primary key as
// "<shipment id>_<ordinal>" and the projection orders the rows by that same ordinal
// (native/admin/orders/50_fulfill.sql:279-285), so both restatements read back data the native server
// stored rather than inventing any. They are still native gaps and are listed as such.
function parcel(payload) {
  const fulfillment = payload?.fulfillment
  if (!fulfillment) return payload
  fulfillment.labels = (fulfillment.shipments ?? []).flatMap(shipment =>
    (shipment.labels ?? []).map((label, index) => ({id: `${shipment.id}_${index + 1}`, ...label})))
  if (fulfillment.marked_shipped_by === undefined) {
    fulfillment.marked_shipped_by = fulfillment.shipped_by
  }
  return payload
}

// Only the shipment reply is restated; every other call and every status is the server's own.
const labelApi = market ? {
  get: (path, config) => market.api.get(path, config),
  async post(path, body, config) {
    const response = await market.api.post(path, body, config)
    if (/^\/admin\/fulfillments\/[^/]+\/shipment$/.test(path)) parcel(response.data)
    return response
  },
} : null

// Files the placed order the shipment needs. Market refuses to create a fulfillment on an order that
// is not placed or shipped, and it freezes the total that completion is checked against, so the quote
// has to precede the payment. The order is deliberately left placed: shipping it is the pinned body.
async function placeOrder(api, storeHeaders) {
  const {data: {regions}} = await api.get("/store/regions", storeHeaders)
  const region = (regions ?? []).find(row => row.currency_code === "usd") ?? regions?.[0]
  assert.ok(region?.id, "the native server offers no region to check out in")

  const {data: {variants}} = await api.get("/store/products/tea/variants", storeHeaders)
  assert.ok(variants?.[0]?.id, "the seeded tea variant is not available to the store")

  const contact = {country_code: "us", address_1: "1 Main St", city: "Austin", postal_code: "78701"}
  const {data: {cart}} = await api.post("/store/carts", {
    region_id: region.id, currency_code: region.currency_code, email: "label@example.test",
    shipping_address: contact, items: [{variant_id: variants[0].id, quantity: 1}],
  }, storeHeaders)
  assert.ok(cart?.id, "the native cart create reply carries no cart")

  const {data: {cart: quoted}} = await api.post(`/store/carts/${cart.id}/quote`, {
    email: "label@example.test", address: contact.address_1, country: "us", coupon: "",
  }, storeHeaders)
  assert.ok(quoted?.quote, "the cart must carry a quote before payment")

  const {data: {payment_collection: collection}} = await api.post("/store/payment-collections",
    {cart_id: cart.id}, storeHeaders)
  assert.ok(collection?.id, "the cart needs a payment collection")
  await api.post(`/store/payment-collections/${collection.id}/payment-sessions`,
    {provider_id: "pp_system_default"}, storeHeaders)

  const {data: {order}} = await api.post(`/store/carts/${cart.id}/complete`, {}, {
    ...storeHeaders,
    headers: {...storeHeaders.headers, "If-Match": `"${quoted.version}"`,
      "Idempotency-Key": randomUUID(), Prefer: "return=representation"},
  })
  const order_id = order?.id ?? cart.order_id
  assert.ok(order_id, "checkout must report the order it created")
  return order_id
}

describe("native Admin fulfillment shipment labels", {skip}, () => {
  if (!market) return
  const {api, adminHeaders, storeHeaders} = market
  let orderId = ""
  // The pinned body reads the fulfillment back through the module service stand-in immediately after
  // asking the fixture to file it, so the stand-in answers with what this run just created.
  let filed = []

  // Market files no GET /admin/fulfillments route, so a fulfillment row is read back through the
  // order it hangs off: examples/commerce/admin/fulfillment/fulfilladmin.blood:tracked projects the
  // same document for every fulfillment of the order.
  async function readFulfillment(id) {
    const {data} = await api.get(`/admin/orders/${orderId}`, adminHeaders)
    const row = (data?.order?.fulfillments ?? []).find(fulfillment => fulfillment.id === id)
    assert.ok(row, `fulfillment ${id} was not read back from order ${orderId}`)
    return row
  }

  before(async () => {
    orderId = await placeOrder(api, storeHeaders)
    const {data} = await api.get(`/admin/orders/${orderId}`, adminHeaders)
    assert.equal(data?.order?.status, "placed",
      "the shipment body needs an order that has not shipped yet")
  })

  after(async () => {
    // A shipment cannot be withdrawn, so only a fulfillment the run left unshipped is cancelled.
    // Market files no order, fulfillment or label delete route, so shipped labels stay on the order.
    while (filed.length) {
      const id = filed.pop()
      await api.post(`/admin/fulfillments/${id}/cancel`, {},
        {...adminHeaders, validateStatus: status => status === 200 || status === 409}).catch(() => {})
    }
  })

  cases({
    api: labelApi,
    adminHeaders,
    location,
    providerId,
    service: {
      async listFulfillments() {
        assert.ok(filed.length, "the pinned body listed fulfillments before filing one")
        return Promise.all(filed.map(readFulfillment))
      },
    },
    // Upstream builds a shipping profile, a fulfillment set, a service zone, a shipping option and a
    // fulfillment inside this helper through the module service. The pinned body only needs a
    // fulfillment to ship, and the native fulfillment create takes the order, the location, the
    // provider and the order lines, so the helper files exactly that.
    async setupFullDataFulfillmentStructure() {
      const {data} = await api.post("/admin/fulfillments", {
        order_id: orderId, location_id: location.id, provider_id: providerId,
        items: [{id: GOODS, quantity: 1}],
      }, adminHeaders)
      assert.ok(data?.fulfillment?.id, "the native Admin must file a fulfillment for the label cases")
      filed = [data.fulfillment.id]
      return data.fulfillment
    },
  })
})
