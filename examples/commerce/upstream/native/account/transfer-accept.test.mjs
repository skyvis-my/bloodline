// Native order transfer acceptance: the admin offer recorded before a bogus token is refused, and the
// storefront request/accept arc that hands the order to the shopper's account.
//
// The two bodies are verbatim Medusa v2.25.6, pinned to commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9
// in ../../sources.json and verified by ./source-check.mjs in this folder, from
// integration-tests/http/__tests__/order/admin/transfer-flow.spec.ts:311-367 and 420-482.
// ./transfer-accept-cases.mts carries nothing but those bodies; this runner supplies api, adminHeaders,
// order, customer, storeHeaders, user, signInToken and getTransferToken.
//
// Market only: native() in ./fixture.mjs takes directories()[0], the native server at MARKET_BASE with the
// demo admin bearer; the reference Medusa server at index 1 is never used. Identities are the closed bearer
// map's subjects: the guest order is placed as alice, signInToken is bob, admin legs run on the admin bearer.
//
import {describe, beforeEach, it} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {cases} from "./transfer-accept-cases.mts"
import {native, shopper, seedCatalog, seedOrder, getTransferToken, bearer} from "./fixture.mjs"

const guestEmail = "tony@stark-industries.com"

const setup = native()
const {api, adminHeaders} = setup
// The bodies spread storeHeaders after their own bearer, so it must carry no identity at all. The
// invalid-token case sends no bearer on purpose, which only holds while storeHeaders stays empty.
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

describe("native Store order transfer acceptance", () => {
  const order = {}
  // Each case uses an independent guest order.
  beforeEach(async () => {
    const placed = await checkout()
    assert.ok(placed?.id, "native seeded no guest order")
    for (const key of Object.keys(order)) delete order[key]
    Object.assign(order, placed)
  })
  it("applies only one competing approval and rejects a replay", async () => {
    const path = "/store/orders/" + order.id + "/transfer/"
    const request = await api.post(path + "request", {}, bearer(signInToken))
    const token = getTransferToken(order.id)
    const changes = await api.get("/admin/orders/" + order.id + "/changes", adminHeaders)
    assert.ok(!JSON.stringify([request.data, changes.data]).includes(token))
    const decide = action => api.post(path + action, {token}, {validateStatus: () => true})
    const results = await Promise.all([decide("accept"), decide("decline")])
    assert.deepEqual(results.map(r => r.status).sort(), [200, 400])
    assert.equal((await decide("accept")).status, 400)
    const {data} = await api.get("/admin/orders/" + order.id + "?fields=+customer_id", adminHeaders)
    assert.equal(data.order.customer_id === customer.id, results[0].status === 200)
  })

  it("withdrawal invalidates the previous guest approval", async () => {
    const path = "/store/orders/" + order.id + "/transfer/"
    const headers = bearer(signInToken)
    await api.post(path + "request", {}, headers)
    const token = getTransferToken(order.id)
    await api.post(path + "cancel", {}, headers)
    await api.post(path + "request", {}, headers)
    const stale = await api.post(path + "accept", {token}, {validateStatus: () => true})
    assert.equal(stale.status, 400)
    const current = await api.post(path + "accept", {token: getTransferToken(order.id)})
    assert.equal(current.data.order.customer_id, customer.id)
  })

  cases({api, adminHeaders, order, customer, storeHeaders, user, signInToken, getTransferToken})
})
