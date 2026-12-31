// Native Store order history: the shopper's own non-draft order list and the anonymous refusal.
//
// Market only, like the rest of native/: directories()[0] is the native server at MARKET_BASE with
// the demo admin bearer; the reference Medusa server at index 1 is never used.
//
// Both bodies are reused unchanged from ./order-history-cases.mjs, the pinned
// integration-tests/http/__tests__/order/store/order.spec.ts:86-98 and :100-107 of Medusa v2.25.6
// (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9, recorded in ../../sources.json and verified by
// ./source-check.mjs in this folder).
//
// Locally authored: the setup below. The native identity map in examples/commerce/storefront/auth.blood
// is a closed list, so the fresh-per-suite shopper the upstream spec mints from its own module container
// cannot be registered here; bob is the only demo shopper no other native suite completes an order as
// (../addresses.test.mjs and ../cart.test.mjs only read and reject as bob). The zero-order guard turns
// another suite's order into a named fixture failure instead of an unexplained count in the pinned body,
// and the draft mirrors ../../parity/store-orders/run.test.mjs:98 so "non draft" discriminates: with no
// second record for the same shopper the list would pass for the wrong reason.
import {before, describe} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {native, shopper, seedCatalog, seedOrder, address} from "./fixture.mjs"
import {cases} from "./order-history-cases.mjs"

const {api, admin, adminHeaders} = native()
const subject = "bob"
const asSubject = () => ({headers: {Authorization: "Bearer " + subject}})

describe("native Store order history", () => {
  const order = {}
  let customer

  before(async () => {
    customer = await shopper(api, "bob@example.test", subject)
    const {data: {orders = []}} = await api.get("/store/orders", asSubject())
    assert.equal(orders.length, 0,
      "the pinned count of one needs a shopper with no prior order; a suite ordered as " + subject)

    const catalog = await seedCatalog({api, admin, tag: randomUUID()})
    const placed = await seedOrder({api, admin, adminHeaders, catalog,
      email: customer.email, token: subject})
    Object.assign(order, placed.order)

    const {draft_order: draft} = await admin("draft-orders", {
      region_id: catalog.region, customer_id: customer.id, email: customer.email,
      items: [{variant_id: catalog.variant.id, quantity: 1}], shipping_address: address,
    })
    assert.ok(draft?.id, "the draft that makes the non-draft filter discriminate is missing")
  })

  cases({api, storeHeaders: {headers: {}}, storeHeadersWithCustomer: asSubject(), order})
})
