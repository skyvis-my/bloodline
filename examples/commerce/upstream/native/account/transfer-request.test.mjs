// Native transfer requests: the guest-account rejection, the denial once the order belongs to another
// registered customer, the admin offer that records a change, and draft-order invisibility from Store.
//
// The four bodies are verbatim Medusa v2.25.6, pinned to commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9
// in ../../sources.json and verified by ./source-check.mjs in this folder, from
// integration-tests/http/__tests__/order/admin/transfer-flow.spec.ts:280-309, 769-796, 798-815, 825-847.
// ./transfer-request-cases.mts carries nothing but those bodies; this runner supplies api, adminHeaders,
// order, customer, storeHeaders and signInToken.
//
// Market only: native() in ./fixture.mjs takes directories()[0], the native server at MARKET_BASE with the
// demo admin bearer; the reference Medusa server at index 1 is never used. Identities are the closed
// bearer map's subjects: orders are placed as alice, signInToken is bob, admin legs run on the admin bearer.
//
import {describe, beforeEach} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {cases} from "./transfer-request-cases.mts"
import {native, shopper, seedCatalog, seedOrder} from "./fixture.mjs"

const guestEmail = "tony@stark-industries.com"
// Upstream restored a snapshot per test and rebuilt the order's owner or draft flag in a nested
// beforeEach. Neither server rewinds here, so the shape each body asserts against is named instead.
const seeds = {
  "should fail to request order transfer to a guest customer": "guest",
  "should not allow a customer to request the order's transfer": "owned",
  "should allow an admin to request the order's transfer": "owned",
  "should not allow a customer to request the draft order's transfer or read it": "draft",
}

const setup = native()
const {api, adminHeaders} = setup
// The bodies spread storeHeaders after their own bearer, so it must carry no identity at all.
const storeHeaders = {headers: {}}
const signInToken = "bob"
const catalog = await seedCatalog({...setup, tag: randomUUID()})
const customer = await shopper(api, "test@email.com", signInToken)
const holder = await shopper(api, "alice@email.com", "alice")
// Body 2 denies a shopper who is not the owner, so the two records must not collapse into one.
assert.ok(holder?.id && customer?.id && holder.id !== customer.id,
  "alice and bob resolve to the same customer, so no body can be denied for another customer")

async function checkout({token = "alice", attach = false} = {}) {
  const {order} = await seedOrder({...setup, catalog, email: guestEmail, token, attach})
  return order
}

// Upstream flipped is_draft_order on the placed row through the order module. Native has no module call
// and POST /admin/draft-orders inserts the same column, so the draft shape is seeded directly.
const draftOrder = () => api.post("/admin/draft-orders", {region_id: catalog.region,
  customer_id: signInToken, items: [{variant_id: catalog.variant.id, quantity: 1}]}, adminHeaders).then(response => response.data.draft_order)

describe("native Admin order transfer requests", () => {
  const order = {}
  beforeEach(async t => {
    const mode = seeds[t.name]
    assert.ok(mode, "no seeded order for " + t.name)
    const placed = mode === "owned" ? await checkout({token: "alice", attach: true})
      : mode === "draft" ? await draftOrder() : await checkout({token: "alice"})
    for (const key of Object.keys(order)) delete order[key]
    assert.ok(placed?.id, "native seeded no " + mode + " order for " + t.name)
    Object.assign(order, placed)
  })
  cases({api, adminHeaders, order, customer, storeHeaders, signInToken})
})
