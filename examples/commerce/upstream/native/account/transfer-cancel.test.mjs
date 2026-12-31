// Native order transfer cancellation: the admin cancel that leaves no change behind, the admin cancel of
// a customer's request, and a customer cancelling their own request from Store.
//
// The three bodies are verbatim Medusa v2.25.6, pinned to commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9
// in ../../sources.json and verified by ./source-check.mjs in this folder, from
// integration-tests/http/__tests__/order/admin/transfer-flow.spec.ts:185-231, 484-539 and 541-603.
// ./transfer-cancel-cases.mjs carries nothing but those bodies; this runner supplies api, adminHeaders,
// order, customer, storeHeaders, user and signInToken.
//
// Market only: native() in ./fixture.mjs takes directories()[0], the native server at MARKET_BASE with
// the demo admin bearer; the reference Medusa server at index 1 is never used. Identities come from the
// closed bearer map: the guest order is placed as alice, signInToken is bob, admin legs use admin.
//
import {describe, beforeEach} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {cases} from "./transfer-cancel-cases.mjs"
import {native, shopper, seedCatalog, seedOrder} from "./fixture.mjs"

const guestEmail = "tony@stark-industries.com"

const setup = native()
const {api, adminHeaders} = setup
// The bodies spread storeHeaders after their own bearer, so it must carry no identity at all.
const storeHeaders = {headers: {}}
const signInToken = "bob"
const catalog = await seedCatalog({...setup, tag: randomUUID()})
const customer = await shopper(api, "test@email.com", signInToken)
// The fixture authenticates as the demo admin subject.
const user = {id:"admin"}

async function checkout({token = "alice", attach = false} = {}) {
  const {order} = await seedOrder({...setup, catalog, email: guestEmail, token, attach})
  return order
}

describe("native Admin order transfer cancellation", () => {
  const order = {}
  // Every body opens a transfer on the order it is handed and one of them cancels it, so the seeded guest
  // order is replaced whole each time rather than relying on a database restore.
  beforeEach(async () => {
    const placed = await checkout()
    assert.ok(placed?.id, "native seeded no guest order")
    for (const key of Object.keys(order)) delete order[key]
    Object.assign(order, placed)
  })
  cases({api, adminHeaders, order, customer, storeHeaders, user, signInToken})
})
