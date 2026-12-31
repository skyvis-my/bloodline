// Repeated canonical selections retire the previous pending session. Read the
// surviving rows through the test-only view to check concurrent writes independently.
import assert from "node:assert/strict"
import {describe, it} from "node:test"
import {expect} from "expect"
import {nativePayments} from "./fixture.mjs"
import {execFileSync} from "node:child_process"
import {cases as pendingReplacement} from "../../payments/pending-replacement.mjs"

const fixture = await nativePayments()
const {api, product, storeHeaders, providerId, regionWithProvider, amount} = fixture

const collectionPath = "/store/payment-collections"
const select = (id, provider = providerId) =>
  api.post(`${collectionPath}/${id}/payment-sessions`, {provider_id: provider}, storeHeaders)
const collect = async cart_id => (await api.post(collectionPath, {cart_id}, storeHeaders)).data.payment_collection
const created = async () => (await fixture.createPaymentCollection(regionWithProvider.id)).paymentCollection
function current(id) {
  assert.match(id, /^paycol_[a-f0-9]{32}$/)
  const rows = execFileSync("psql", ["-XAtq", "-v", "ON_ERROR_STOP=1", "-U", "payment_fixture",
    "-c", `SELECT coalesce(json_agg(json_build_object('id',id,'status',status)), '[]')
           FROM public.current_fixture_sessions WHERE payment_collection_id = '${id}'`],
    {encoding:"utf8", env:{...process.env, PGPASSWORD: process.env.PAYMENT_FIXTURE_PASSWORD}})
  return JSON.parse(rows)
}

// Both surfaces project the collection with its single session plus the session itself
// (examples/commerce/native/sql/23_sessions.sql:88-98, examples/commerce/admin/migrations/94-96/96_region_providers.sql:19-27).
async function opened(response) {
  const {data} = await response
  const collected = data.payment_collection
  assert.deepEqual(Object.keys(collected).sort(), ["amount", "currency_code", "id", "payment_sessions"])
  assert.equal(collected.payment_sessions.length, 1)
  const [session] = collected.payment_sessions
  assert.deepEqual(Object.keys(session).sort(), ["amount", "currency_code", "data", "id", "provider_id", "status"])
  assert.equal(data.payment_session.id, session.id)
  assert.equal(session.provider_id, providerId)
  assert.equal(session.status, "pending")
  return {collected, session}
}

describe("native Store duplicate payment session creation", () => {
  pendingReplacement(fixture)

  it("keeps one current session when the same provider is selected twice at once", async () => {
    const collection = await created()
    const settled = await Promise.all([select(collection.id).catch(error => error),
      select(collection.id).catch(error => error)])
    const [first, second] = settled
    // A concurrent duplicate is served, not refused: the collection row is taken for update before the
    // write (examples/commerce/admin/payments/sessiondata.blood:164) and the insert yields to the
    // existing current row (examples/commerce/admin/payments/payments.blood:148-149).
    for (const response of settled) {
      assert.equal(response.status, 200, "a duplicate selection must not be refused")
    }
    const {collected: before, session: earlier} = await opened(first)
    const {collected: after, session: later} = await opened(second)
    assert.equal(before.id, collection.id)
    assert.equal(after.id, collection.id)
    assert.equal(after.amount, amount)
    assert.equal(after.currency_code, "usd")
    const survivors = await current(collection.id)
    assert.equal(survivors.length, 1, "exactly one session may stay current")
    // Concurrent requests may complete in either order.
    assert.ok([earlier.id, later.id].includes(survivors[0].id), "the survivor must be one of the reported sessions")
    expect(survivors[0]).toEqual(expect.objectContaining({status: "pending"}))
  })

  it("keeps the collection and its amount across a repeated selection", async () => {
    const collection = await created()
    const {session: earlier} = await opened(select(collection.id))
    const {collected, session: later} = await opened(select(collection.id))
    assert.equal(collected.id, collection.id, "a repeated selection must not mint a second collection")
    assert.equal(collected.amount, amount)
    assert.equal(collected.currency_code, "usd")
    assert.equal(later.currency_code, "usd")
    assert.equal(later.amount, amount)
    assert.deepEqual(later.data, {})
    expect(await current(collection.id)).toEqual([expect.objectContaining({id: later.id, status: "pending"})])
    assert.notEqual(earlier.id, later.id)
    await assert.rejects(fixture.patchSession(collection.id, earlier.id, {obsolete:true}),
      error => error.response?.status === 404)
  })

  it("separates sessions created for two collections of the same provider", async () => {
    const [first, second] = await Promise.all([created(), created()])
    assert.notEqual(first.id, second.id)
    const [earlier, later] = await Promise.all([opened(select(first.id)), opened(select(second.id))])
    assert.notEqual(earlier.session.id, later.session.id, "uniqueness is per collection, not per provider")
    expect(await current(first.id)).toEqual([expect.objectContaining({id: earlier.session.id})])
    expect(await current(second.id)).toEqual([expect.objectContaining({id: later.session.id})])
    const again = await opened(select(first.id))
    assert.equal(again.collected.id, first.id)
    expect(await current(second.id)).toEqual([expect.objectContaining({id: later.session.id})])
  })

  it("replays the stored collection instead of creating a second one", async () => {
    const {cart, paymentCollection} = await fixture.createPaymentCollection(regionWithProvider.id)
    const again = await collect(cart.id)
    // Creation is guarded by the cart plus version, so a repeat is not a duplicate collection
    // (examples/commerce/native/sql/23_sessions.sql:54-70, examples/commerce/admin/payments/payments.blood:73-90).
    assert.deepEqual(again, paymentCollection)
    assert.equal(again.id, paymentCollection.id)
    assert.equal(again.version, paymentCollection.version)
    const {session} = await opened(select(paymentCollection.id))
    const after = await collect(cart.id)
    assert.equal(after.id, paymentCollection.id)
    assert.equal(after.version, paymentCollection.version)
    // The session list is read at request time, so the replay reflects the session without adding a row
    // (examples/commerce/native/sql/23_sessions.sql:72-77, examples/commerce/admin/payments/payments.blood:101-103).
    assert.equal(after.sessions.length, 1)
    assert.equal(after.sessions[0].status, "pending")
    expect(await current(paymentCollection.id)).toEqual([expect.objectContaining({id: session.id})])
    assert.notEqual((await created()).id, paymentCollection.id)
  })

  it("refuses a duplicate selection on a stale collection without adding a session", async () => {
    const {cart, paymentCollection} = await fixture.createPaymentCollection(regionWithProvider.id)
    const {session} = await opened(select(paymentCollection.id))
    const {data: {cart: moved}} = await api.post(`/store/carts/${cart.id}/line-items`,
      {variant_id: product.variants[0].id, quantity: 1}, storeHeaders)
    assert.ok(moved.version > paymentCollection.version, "a line item must advance the cart version")
    const error = await select(paymentCollection.id).catch(cause => cause)
    assert.equal(error.response?.status, 412)
    // A refusal must not leave a second current row behind; the one row may itself be replaced by the
    // retirement that runs ahead of the staleness check, so only the count and identity are asserted.
    const survivors = await current(paymentCollection.id)
    assert.ok(survivors.length <= 1, "a refused duplicate cannot add a current session")
    for (const survivor of survivors) {
      assert.equal(survivor.id, session.id)
    }
  })
})
