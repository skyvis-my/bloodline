// Currency settings on the native server: the pinned Medusa admin catalog cases, the native
// /admin/currencies HTTP surface, and how supported currencies meet the store document.
//
// Reused pinned text: currency/admin-currencies.mjs, which sources.json records as
// "adminCurrencies" for integration-tests/http/__tests__/currency/admin/currency.spec.ts lines
// 21-49, 51-65 and 67-94 at Medusa v2.25.6 (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9).
// That spec ends at line 99, so the catalog block below is the whole upstream file's coverage.
//
// Every other body is written for this host, not copied: the read-window cases follow the Market
// block in currency/currency.test.mjs and the native checks in
// native/admin/pricing/locales.blood:130-159, and the settings cases follow
// native/admin/pricing/stores.blood:111-170 with store.spec.ts:108-240 as the shape to match.
import {after, before, describe, it} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases as catalog} from "../../currency/admin-currencies.mjs"

// Index 0 is the native market server. This slice never touches the reference Medusa host.
const [{api, adminHeaders, storeHeaders}] = directories()
const coins = "/admin/currencies"

const list = async (suffix) => (await api.get(coins + suffix, adminHeaders)).data
const refused = async (suffix, status, headers = adminHeaders) => assert.rejects(
  api.get(coins + suffix, headers), (error) => error.response?.status === status)
const rejected = async (suffix) => {
  const outcome = await api.get(coins + suffix, adminHeaders).then((ok) => ok, (error) => error)
  return outcome.response ?? assert.fail(coins + suffix + " did not fail")
}

describe("native admin currency catalog", () => catalog({api, adminHeaders}))

describe("native admin currency reads", () => {
  it("refuses a storefront shopper on the admin catalog and its detail route", async () => {
    for (const suffix of ["", "/usd", "/usd?fields=code"]) {
      await refused(suffix, 403, storeHeaders)
    }
  })

  it("returns exactly the requested fields", async () => {
    assert.deepEqual(await list("/jpy?fields=code,decimal_digits"),
      {currency: {code: "jpy", decimal_digits: 0}})
    assert.deepEqual(await list("/jpy?fields=name"), {currency: {name: "Japanese Yen"}})
    assert.deepEqual(Object.keys((await list("/jpy")).currency).sort(),
      ["code", "decimal_digits", "name", "rounding", "symbol", "symbol_native"])
    assert.deepEqual((await list("?code[]=eur&fields=code,name")).currencies,
      [{code: "eur", name: "Euro"}])
  })

  it("adds the native rounding member to a detail projection", async () => {
    // The path code folds to the stored spelling, and +<name> extends the default field set.
    const {currency} = await list("/USD?fields=+raw_rounding")
    assert.equal(currency.code, "usd")
    assert.equal(Object.keys(currency).length, 7)
    assert.equal(typeof currency.raw_rounding.value, "string")
    assert.equal(currency.raw_rounding.precision, 20)
  })

  it("refuses list query names on the detail route", async () => {
    for (const suffix of ["/jpy?fields=code&limit=1", "/jpy?code=jpy", "/jpy?order=code"]) {
      await refused(suffix, 400)
    }
  })

  it("windows the code filter with order, limit, count and offset", async () => {
    assert.deepEqual(await list("?code[]=jpy&code[]=usd&order=-code&fields=code&limit=1"),
      {currencies: [{code: "usd"}], count: 2, limit: 1, offset: 0})
    assert.deepEqual(await list("?code[]=jpy&code[]=usd&order=-code&fields=code&limit=1&offset=1"),
      {currencies: [{code: "jpy"}], count: 2, limit: 1, offset: 1})
    const indexed = await list("?code[0]=USD&code[1]=EUR&fields=code&order=code")
    assert.deepEqual(indexed.currencies, [{code: "eur"}, {code: "usd"}])
    assert.deepEqual([indexed.count, indexed.limit, indexed.offset], [2, 200, 0])
    const empty = await list("?limit=0")
    assert.deepEqual([empty.currencies.length, empty.count], [0, 128])
  })

  it("searches with q and pages past the matches", async () => {
    assert.deepEqual(await list("?q=haitian&offset=3"),
      {currencies: [], count: 1, limit: 200, offset: 3})
    assert.deepEqual(await list("?q=Japanese&fields=code,decimal_digits"),
      {currencies: [{code: "jpy", decimal_digits: 0}], count: 1, limit: 200, offset: 0})
    assert.equal((await list("?order=code&limit=1&fields=code")).currencies[0].code, "aed")
    assert.equal((await list("?order=-code&limit=1&fields=code")).currencies[0].code, "zwl")
  })

  it("refuses a query the read window does not accept", async () => {
    for (const suffix of ["?order=private", "?q=one&q=two", "?fields=tenant", "?offset=-1",
      "?limit=1001", "?offset=1000001", "?q=", "?code=USDD", "?code=USD&code=USD"]) {
      await refused(suffix, 400)
    }
  })

  it("answers not found for a code the catalog does not hold", async () => {
    const missing = await rejected("/zzz")
    assert.equal(missing.status, 404)
    assert.deepEqual(missing.data,
      {type: "not_found", message: "Currency with code: zzz was not found"})
    // A malformed path code folds rather than parses, so it reads as absent too.
    assert.equal((await rejected("/usdd")).status, 404)
  })
})

describe("native store currency settings", () => {
  const seeded = []
  let storeId = ""
  let extra = ""

  const read = async () => (await api.get("/admin/stores/" + storeId, adminHeaders)).data.store
  const apply = async (body) => (await api.post("/admin/stores/" + storeId, body, adminHeaders)).data.store
  const refusedPatch = async (body) => {
    const outcome = await api.post("/admin/stores/" + storeId, body, adminHeaders)
      .then((ok) => ok, (error) => error)
    return outcome.response ?? assert.fail("store patch " + JSON.stringify(body) + " was accepted")
  }
  const marks = (store) => store.supported_currencies
    .map(({currency_code, is_default}) => ({currency_code, is_default}))
  const replay = () => seeded.map(({currency_code, is_default}) => ({currency_code, is_default}))

  before(async () => {
    const {stores} = (await api.get("/admin/stores", adminHeaders)).data
    assert.ok(stores.length > 0, "the native seed carries no store")
    storeId = stores[0].id
    // The store document already names the codes, so the suite replays them on the way out.
    seeded.push(...marks(stores[0]))
    assert.ok(seeded.some((coin) => coin.is_default), "the seeded store has no default currency")
    for (const code of ["eur", "sek", "cad"]) {
      if (!seeded.some((coin) => coin.currency_code === code)) { extra = code; break }
    }
    assert.ok(extra, "the seeded store holds every spare currency")
  })

  after(async () => {
    if (storeId && seeded.length > 0) await apply({supported_currencies: seeded})
  })

  it("refuses a storefront shopper on the store currency settings", async () => {
    await assert.rejects(api.post("/admin/stores/" + storeId,
      {supported_currencies: [{currency_code: "usd", is_default: true}]}, storeHeaders),
    (error) => error.response?.status === 403)
  })

  it("adds a currency to the store without moving the default", async () => {
    const wanted = replay()
    wanted.push({currency_code: extra, is_default: false})
    const default_code = seeded.find((coin) => coin.is_default).currency_code
    const added = await apply({supported_currencies: wanted})
    assert.deepEqual(marks(added), wanted)
    assert.equal(added.default_currency_code, default_code)
    assert.deepEqual(marks(await read()), wanted, "the added currency did not persist")
  })

  it("flips the store default currency", async () => {
    const wanted = [{currency_code: extra, is_default: true}]
      .concat(seeded.map(({currency_code}) => ({currency_code, is_default: false})))
    const flipped = await apply({supported_currencies: wanted})
    assert.deepEqual(marks(flipped), wanted)
    assert.equal(flipped.default_currency_code, extra)
    assert.equal((await read()).default_currency_code, extra, "the flipped default did not persist")
    assert.equal((await list("/" + extra)).currency.code, extra)
  })

  it("refuses a currency the catalog does not hold and keeps the store intact", async () => {
    const wanted = replay()
    assert.deepEqual(marks(await apply({supported_currencies: wanted})), wanted)
    for (const code of ["zzz", "e1u", "usdd"]) {
      const refusal = await refusedPatch({supported_currencies:
        wanted.concat([{currency_code: code, is_default: false}])})
      assert.equal(refusal.status, 400, code + " joined the store currencies")
      // A code that folds but is absent from the catalog, or does not fold at all, earns the
      // generic refusal rather than the named rule, and the handler rolls back.
      assert.equal(refusal.data?.message, "Invalid request")
      assert.equal(refusal.data?.type, undefined, code + " named an error type")
      assert.deepEqual(marks(await read()), wanted, code + " left the store document changed")
    }
    assert.deepEqual((await list("?code[]=zzz")).currencies, [])
  })

  it("names the default-currency rules the store module checks first", async () => {
    const wanted = replay()
    await apply({supported_currencies: wanted})
    const rules = [
      {body: {supported_currencies: [{currency_code: extra}]},
        message: "There should be a default currency set for the store"},
      {body: {supported_currencies: [{currency_code: "usd", is_default: true},
        {currency_code: "eur", is_default: true}]},
        message: "Only one default currency is allowed"},
      {body: {supported_currencies: [{currency_code: "eur", is_default: true},
        {currency_code: "EUR"}]},
        message: "Duplicate currency codes: eur"},
      {body: {supported_currencies: [{code: "eur", is_default: true}]}}]
    for (const {body, message} of rules) {
      const refusal = await refusedPatch(body)
      assert.equal(refusal.status, 400, JSON.stringify(body) + " was accepted")
      if (message === undefined) {
        assert.equal(refusal.data?.message, "Invalid request")
      } else {
        assert.deepEqual(refusal.data, {type: "invalid_data", message})
      }
      assert.deepEqual(marks(await read()), wanted)
    }
  })

  it("keeps store settings out of the catalog", async () => {
    const whole = await list("?limit=0")
    assert.deepEqual([whole.count, whole.currencies.length], [128, 0])
    const wanted = replay()
    wanted.push({currency_code: extra, is_default: false})
    await apply({supported_currencies: wanted})
    const listed = await list("?order=code&fields=code")
    assert.deepEqual([listed.count, listed.currencies.length], [128, 128])
    for (const {currency_code} of (await read()).supported_currencies) {
      assert.equal((await list("/" + currency_code)).currency.code, currency_code)
    }
  })
})
