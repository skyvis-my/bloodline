// Native store settings, run against directories()[0] (the native/market server) only.
// The reference Medusa server at index 1 is never touched by this suite.
import {after, beforeEach, describe, it} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "../../parity/store/cases.mjs"

const [{api, adminHeaders}] = directories()

// The fixture is ported unchanged from parity/store/run.test.mjs, which pins upstream
// store.spec.ts:35-42. Upstream keeps default_sales_channel_id "sc_12345" although no such channel
// exists on either server, and the native route agrees: the member is checked by shape only
// (bloodline.identifier at admin/channels/stores.blood:194-203) and market.stores stores it as
// checked text with no foreign key (admin/migrations/99/99_store_currencies.sql:9-10), so an
// unknown but well-formed handle is kept verbatim. The id is therefore left exactly as upstream
// wrote it rather than swapped for a created channel, and "reads the fixture settings back" below
// pins that behaviour. Setting a real channel id is already exercised by
// parity/store-lines/run.test.mjs:51, which needs it to reach storefront lines.
const fixture = {
  name: "New store",
  supported_currencies: [
    { currency_code: "usd", is_default: true },
    { currency_code: "dkk" },
  ],
  default_sales_channel_id: "sc_12345",
}

// parity/store/run.test.mjs resolves the URI inside beforeEach, so with no seeded store it would
// POST /admin/stores once per test and leave several "New store" rows behind, which breaks the
// pinned search case. The handle is resolved once instead; every hook then patches that store.
async function resolve() {
  const {status, data} = await api.get("/admin/stores", adminHeaders)
  assert.equal(status, 200, "the native store list route must answer before any case runs")
  const [seed] = data.stores ?? []
  if (!seed) {
    // No default store to reuse. Native Commerce routes no DELETE /admin/stores/{id}, so the
    // created store stays for the rest of the group run; the group starts from a fresh database.
    const created = await api.post("/admin/stores", fixture, adminHeaders)
    assert.equal(created.status, 200)
    return {id: created.data.store.id, original: null}
  }
  return {
    id: seed.id,
    original: {
      name: seed.name,
      default_sales_channel_id: seed.default_sales_channel_id ?? null,
      supported_currencies: (seed.supported_currencies ?? [])
        .map(({currency_code, is_default}) => ({currency_code, is_default})),
    },
  }
}

const {id, original} = await resolve()
const store = {id}
const path = "/admin/stores/" + id

async function apply() {
  const {status, data} = await api.post(path, fixture, adminHeaders)
  assert.equal(status, 200)
  assert.equal(data.store.name, fixture.name)
}

const read = async () => (await api.get(path, adminHeaders)).data.store
const listed = async () => (await api.get("/admin/stores", adminHeaders))
  .data.stores.find(row => row.id === store.id)
const patch = async body => (await api.post(path, body, adminHeaders)).data.store
const coins = row => row.supported_currencies.map(({currency_code, is_default}) => [currency_code, is_default])

describe("native admin store settings", () => {
  beforeEach(apply)
  cases({api, adminHeaders, store})
})

describe("native admin store settings read-back", () => {
  beforeEach(apply)
  after(async () => {
    if (original) await api.post(path, original, adminHeaders)
  })

  it("reads the fixture settings back through GET /admin/stores/{id}", async () => {
    const single = await read()
    // Both routes render market.store_document, so the one-row answer is the list row.
    assert.deepEqual(single, await listed())
    assert.equal(single.id, store.id)
    assert.equal(single.name, "New store")
    assert.equal(single.default_sales_channel_id, "sc_12345")
    assert.deepEqual(coins(single), [["usd", true], ["dkk", false]])
    assert.equal(single.currency, "usd")
    assert.equal(single.default_currency_code, "usd")
    assert.equal(typeof single.created_at, "string")
    assert.equal(typeof single.updated_at, "string")
  })

  it("keeps currency and channel when only the name is patched", async () => {
    const renamed = await patch({name: "  Trimmed shop  "})
    assert.equal(renamed.name, "Trimmed shop")
    assert.equal(renamed.default_sales_channel_id, "sc_12345")
    assert.equal(renamed.default_currency_code, "usd")
    assert.deepEqual(coins(renamed), [["usd", true], ["dkk", false]])
    assert.deepEqual(await read(), renamed)
  })

  it("moves the default currency with the is_default member", async () => {
    const moved = await patch({supported_currencies: [
      { currency_code: "dkk", is_default: true },
      { currency_code: "usd" },
    ]})
    assert.deepEqual(coins(moved), [["dkk", true], ["usd", false]])
    assert.equal(moved.currency, "dkk")
    assert.equal(moved.default_currency_code, "dkk")
    assert.equal(moved.name, "New store")
    assert.equal(moved.default_sales_channel_id, "sc_12345")
    assert.deepEqual(await read(), moved)
  })

  it("refuses two default currencies before writing anything", async () => {
    const err = await api.post(path, {supported_currencies: [
      { currency_code: "eur", is_default: true },
      { currency_code: "jpy", is_default: true },
    ]}, adminHeaders).catch(error => error)
    assert.equal(err.response?.status, 400)
    assert.equal(err.response?.data?.type, "invalid_data")
    assert.equal(err.response?.data?.message, "Only one default currency is allowed")
    const kept = await read()
    assert.equal(kept.name, "New store")
    assert.deepEqual(coins(kept), [["usd", true], ["dkk", false]])
    assert.equal(kept.default_currency_code, "usd")
  })

  it("refuses a repeated currency code and names it", async () => {
    const err = await api.post(path, {supported_currencies: [
      { currency_code: "usd", is_default: true },
      { currency_code: "USD" },
    ]}, adminHeaders).catch(error => error)
    assert.equal(err.response?.status, 400)
    assert.equal(err.response?.data?.type, "invalid_data")
    assert.equal(err.response?.data?.message, "Duplicate currency codes: usd")
    assert.deepEqual(coins(await read()), [["usd", true], ["dkk", false]])
  })

  it("refuses a blank store name", async () => {
    const err = await api.post(path, {name: "   "}, adminHeaders).catch(error => error)
    assert.equal(err.response?.status, 400)
    assert.equal((await read()).name, "New store")
  })

  it("answers 404 for a store handle the tenant does not have", async () => {
    await assert.rejects(api.get("/admin/stores/store-absent-native", adminHeaders),
      error => error.response?.status === 404)
  })
})
