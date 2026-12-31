// Native Store order read: fetching the shopper's own order, the pivot guard on ?fields= projections,
// the order's own customer and cart, and the fulfillment payload redaction after an Admin fulfillment.
//
// Market only, like the rest of native/: directories()[0] is the native server at MARKET_BASE with the
// demo admin bearer; the reference Medusa server at index 1 is never used.
//
// The four bodies are reused unchanged from ./order-read-cases.mjs, the pinned
// integration-tests/http/__tests__/order/store/order.spec.ts:111-122, :124-140, :142-160 and :162-183 of
// Medusa v2.25.6 (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9, recorded in ../../sources.json and
// verified by ./source-check.mjs in this folder).
//
// Locally authored: the setup below and the seeded catalog behind it. Alice carries this slice because
// none of these bodies count a shopper's orders, so the shared default store identity is safe; bob stays
// reserved for ./order-history.test.mjs, which does assert an exact list length.
//
import assert from "node:assert/strict"
import {before, describe, it} from "node:test"
import {randomUUID} from "node:crypto"
import {native, shopper, seedCatalog, seedOrder} from "./fixture.mjs"
import {cases} from "./order-read-cases.mjs"

const {api, admin, adminHeaders} = native()
const subject = "alice"

describe("native Store order read", () => {
  const order = {}
  const customer = {}
  const seeder = {}

  before(async () => {
    Object.assign(customer, await shopper(api, "alice@example.test", subject))
    const catalog = await seedCatalog({api, admin, tag: randomUUID()})
    const placed = await seedOrder({api, admin, adminHeaders, catalog,
      email: customer.email, token: subject})
    Object.assign(order, placed.order)
    Object.assign(seeder, {stockLocation: catalog.location, shippingOption: catalog.shippingOption})
  })

  cases({api, adminHeaders, storeHeaders: {headers: {Authorization: "Bearer " + subject}},
    storeHeadersWithCustomer: {headers: {Authorization: "Bearer " + subject}},
    order, customer, seeder})

  it("tracks fulfillment quantities through shipment and delivery", async () => {
    const depot = await seedCatalog({api, admin, tag: randomUUID()})
    const {order: placed} = await seedOrder({api, admin, adminHeaders,
      catalog: depot, email: customer.email, token: subject})
    const path = '/admin/orders/' + placed.id
    const created = await api.post(path + '/fulfillments', {
      location_id: depot.location.id, shipping_option_id: depot.shippingOption.id,
      items: [{id: placed.items[0].id, quantity: 1}]
    }, adminHeaders)
    const fulfillment = path + '/fulfillments/' + created.data.order.fulfillments[0].id
    for (const [action, status, shipped, delivered] of [
      ['', 'fulfilled', 0, 0], ['/shipments', 'shipped', 1, 0], ['/mark-as-delivered', 'delivered', 1, 1]
    ]) {
      if (action) await api.post(fulfillment + action, action === '/shipments' ? {labels: []} : {}, adminHeaders)
      const {data} = await api.get(path, adminHeaders)
      assert.deepEqual(data.order.items[0].detail, {quantity: 1, fulfilled_quantity: 1,
        shipped_quantity: shipped, delivered_quantity: delivered})
      const store = await api.get('/store/orders/' + placed.id, {headers: {Authorization: 'Bearer ' + subject}})
      assert.equal(store.data.order.fulfillment_status, status)
    }
  })
})
