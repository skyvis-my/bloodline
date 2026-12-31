// Native Store order detail: the ?fields= pivot guard, the order's own customer and cart, and the
// fulfillment redaction that follows an Admin fulfillment.
//
// Market only, like the rest of native/: directories()[0] is the native server at MARKET_BASE with the
// demo admin bearer; the reference Medusa server at index 1 is never used.
//
// The three bodies are reused unchanged from ./detail-cases.mjs, the pinned
// integration-tests/http/__tests__/order/store/order.spec.ts:124-140, :142-160 and :162-183 of Medusa
// v2.25.6 (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9, recorded in ../../sources.json and verified
// by ./source-check.mjs in this folder).
//
// Locally authored: the setup below and the ownership matrix. Upstream reads the detail route with
// storeHeaders and no customer session, which is the leak this lane closes: admin/operations.blood:982
// files /store/orders/{id} as .Authenticated, admin/server.blood:550 denies a store read carrying no
// Authorization header, and native/sql/33_orderread.sql:160 returns a document
// only for the subject the order was cut from. storeHeaders therefore carries that session here, which
// keeps every pinned assertion live (the pivot guard still has to hide other orders from a caller who is
// allowed to read this one), and the anonymous read is asserted separately below rather than assumed.
//
// Alice carries this slice because no pinned body counts a shopper's orders; bob stays reserved for
// ../account/order-history.test.mjs, which asserts an exact list length, and newbie for
// ../../parity/store-orders/run.test.mjs, which does the same.
import assert from "node:assert/strict"
import {before, describe, it} from "node:test"
import {randomUUID} from "node:crypto"
import {native, shopper, seedCatalog, seedOrder} from "../account/fixture.mjs"
import {cases} from "./detail-cases.mjs"

const {api, admin, adminHeaders} = native()
const subject = "alice"
const as = token => ({headers: {Authorization: "Bearer " + token}})

describe("native Store order detail", () => {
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

  cases({api, adminHeaders, storeHeaders: as(subject), order, customer, seeder})

  it("refuses the detail route to callers the order does not belong to", async () => {
    const path = "/store/orders/" + order.id
    // credentials() in admin/server.blood denies a store read with no Authorization header, and
    // critical.Fault.Denied answers 403 rather than upstream's 401.
    const anonymous = await api.get(path, {headers: {}, validateStatus: status => status !== 200})
    assert.equal(anonymous.status, 403, "an unauthenticated shopper was handed an order document")
    assert.equal(anonymous.data.order, undefined, "the refusal still carried an order document")
    assert.equal(anonymous.data.message, "Access denied")

    // A known shopper in the same tenant and a caller in another tenant both read the not-found
    // refusal, so nobody can tell an order that exists from one that does not through this route.
    for (const token of ["bob", "other", "second-admin"]) {
      const stranger = await api.get(path, {...as(token), validateStatus: status => status !== 200})
      assert.equal(stranger.status, 404, token + " read an order that is not theirs")
      assert.equal(stranger.data.order, undefined)
    }

    // The same id stays readable by its owner, so the refusals above scope the route rather than
    // disabling it.
    const {data: {order: owned}} = await api.get(path, as(subject))
    assert.equal(owned.id, order.id)
    assert.equal(owned.customer, undefined, "customer details need an explicit field selection")
    assert.equal(owned.subject, undefined, "the internal subject must not reach the wire")
    assert.equal(owned.metadata, undefined, "stored order metadata must not reach the wire")
  })
})
