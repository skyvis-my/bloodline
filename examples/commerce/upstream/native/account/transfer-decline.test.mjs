// Native order transfer decline: the original customer declining a pending offer, and the refusal of a
// decline that presents the wrong credential.
//
// The two bodies are verbatim Medusa v2.25.6, pinned to commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9
// in ../../sources.json and verified by ./source-check.mjs in this folder, from
// integration-tests/http/__tests__/order/admin/transfer-flow.spec.ts:605-675 and 677-752.
// ./transfer-decline-cases.mts carries nothing but those bodies; this runner supplies api, adminHeaders,
// order, customer, storeHeaders, signInToken and getTransferToken.
//
// Market only: native() in ./fixture.mjs takes directories()[0], the native server at MARKET_BASE with the
// demo admin bearer; the reference Medusa server at index 1 is never used. Identities are the closed bearer
// map's subjects: the guest order is placed as alice, signInToken is bob, admin legs run on the admin bearer.
//
import {describe, beforeEach} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {cases} from "./transfer-decline-cases.mts"
import {native, shopper, seedCatalog, seedOrder, getTransferToken} from "./fixture.mjs"

const guestEmail = "tony@stark-industries.com"

const setup = native()
const {api, adminHeaders} = setup
// The bodies spread storeHeaders after their own bearer, so it must carry no identity at all. The
// decline without a proper token is sent with no bearer, which only holds while storeHeaders is empty.
const storeHeaders = {headers: {}}
const signInToken = "bob"
const catalog = await seedCatalog({...setup, tag: randomUUID()})
const customer = await shopper(api, "test@email.com", signInToken)

async function checkout({token = "alice", attach = false} = {}) {
  const {order} = await seedOrder({...setup, catalog, email: guestEmail, token, attach})
  return order
}

describe("native Store order transfer decline", () => {
  const order = {}
  // Both bodies open a pending offer on the order they are handed, so it is reseeded whole each time.
  beforeEach(async () => {
    const placed = await checkout()
    assert.ok(placed?.id, "native seeded no guest order")
    for (const key of Object.keys(order)) delete order[key]
    Object.assign(order, placed)
  })
  cases({api, adminHeaders, order, customer, storeHeaders, signInToken, getTransferToken})
})
