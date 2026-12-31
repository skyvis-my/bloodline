// Native Admin locale settings: registration, the label/name field shape, duplicate and malformed
// tag rejection, list filter and paging strictness, and the rule that a registered tag stays out of
// Store results until the store lists it in supported_locales.
//
// Market only, like the rest of native/: directories()[0] is the native server at MARKET_BASE with
// the demo admin bearer and the Alice shopper; the reference Medusa server at index 1 is never used.
//
// The nine read bodies are reused unchanged from ../../parity/locale/cases.mjs, the pinned
// integration-tests/http/__tests__/translation/admin/locale.spec.ts:24-196 of Medusa v2.25.6 (commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9, recorded in ../../sources.json and verified by
// ../../check.mjs). Nothing new is pinned here: that commit ships only GET handlers under
// packages/medusa/src/api/admin/locales, so no upstream it() body covers registration, a duplicate
// tag, a malformed tag or a locale delete. Those bodies state the native contract instead, from
// examples/commerce/admin/localization/locales.blood:9 (canonical), :29 (create, 400 and 409 paths)
// and admin/localization/localeread.blood:33 (:46 unknown selector, :59 read by code), with the
// status map in examples/commerce/critical/responses/errors.blood:19.
//
// Boundary: the Store supported_locales cases and their appContainer stub belong to ../store.test.mjs.
// This suite only reads the store's list, attaches twice inside one body to prove the exclusion rule
// from the Admin side, and restores the list it found.
import {after, before, describe, it} from "node:test"
import assert from "node:assert/strict"
import {expect} from "expect"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases as localeReads} from "../../parity/locale/cases.mjs"

const [{api, adminHeaders, storeHeaders}] = directories()

// Medusa seeds these five from the translation loader at boot; the native server reports the tags its
// tenant registered, so the reused by-code bodies need them registered first. Same codes, labels and
// missing-only guard as ../../parity/locale/run.test.mjs, which keeps a re-run against a live server
// from tripping the duplicate rule.
const labels = {"en-US":"English (United States)","fr-FR":"French (France)",
  "de-DE":"German (Germany)","es-ES":"Spanish (Spain)","ja-JP":"Japanese (Japan)"}

// The triple ../store.test.mjs leaves the store on, so neither suite disturbs the other's reads.
const supported = ["en-US","fr-FR","de-DE"]

// Tags this slice may register. A numeric region keeps them out of the 52-tag platform catalog, so the
// catalog rows and names the reused bodies count and name stay untouched.
const pool = ["qzz-Latn-901","qzz-Latn-902","qzz-Latn-903","qzz-Latn-904","qzz-Latn-905",
  "qzz-Latn-906","qzz-Latn-907","qzz-Latn-908","qzz-Latn-909","qzz-Latn-910"]

describe("native Admin locale settings", () => {
  const store = {}
  let baseline = []

  const listed = async code => (await api.get("/admin/locales?code="+code, adminHeaders)).data.count
  const lookup = async code => (await api.get("/admin/locales/"+code,
    {...adminHeaders, validateStatus: status => status===200||status===404})).status
  const refused = async call => (await call.catch(error => error.response ?? {status: 0})).status
  const storeTags = async () =>
    (await api.get("/store/locales", storeHeaders)).data.locales.map(locale => locale.code)
  const attach = async codes => (await api.post("/admin/stores/"+store.id,
    {supported_locales: codes.map(locale_code => ({locale_code}))}, adminHeaders)).data.store

  // A tag this run has not taken yet. The pool is walked, not counted, so a body that claims a tag and
  // then fails to register it costs the next run nothing.
  const claim = async () => {
    for (const locale of pool) if (await listed(locale) === 0) return locale
    return assert.fail("every pool tag is registered; run against a fresh fixture database")
  }

  const ensure = async (locale, name) => {
    if (await lookup(locale) === 200) return
    await api.post("/admin/locales", name ? {locale, name} : {locale}, adminHeaders)
  }

  before(async () => {
    for (const [locale, name] of Object.entries(labels)) await ensure(locale, name)
    const {data: {stores}} = await api.get("/admin/stores", adminHeaders)
    assert.ok(stores[0]?.id, "the fixture exposes no store")
    Object.assign(store, stores[0])
    baseline = stores[0].supported_locales.map(locale => locale.locale_code)
    expect((await attach(supported)).supported_locales.map(locale => locale.locale_code))
      .toEqual(supported)
  })

  after(async () => {
    // Detaches every tag this suite linked, and only those: the links go back to the list found above.
    // Registrations stay, because neither server has a locale delete route at this commit.
    await attach(baseline)
    expect(await storeTags()).toEqual(baseline)
  })

  describe("upstream listing and retrieval", () => localeReads({api, adminHeaders}))

  it("registers a tag the platform catalog does not carry", async () => {
    const locale = await claim()
    const {data} = await api.post("/admin/locales", {locale, name:"Native settings trial"}, adminHeaders)
    expect(data.locale).toEqual(locale)

    const found = (await api.get("/admin/locales/"+locale, adminHeaders)).data.locale
    expect(Object.keys(found).sort()).toEqual(["code","name"])
    expect(found).toEqual({code: locale, name:"Native settings trial"})
    expect(await listed(locale)).toEqual(1)
  })

  it("names a bare registration with the tag itself", async () => {
    const locale = await claim()
    const {status} = await api.post("/admin/locales", {locale}, adminHeaders)
    expect(status).toEqual(200)
    expect((await api.get("/admin/locales/"+locale, adminHeaders)).data.locale)
      .toEqual({code: locale, name: locale})
  })

  it("refuses a second registration of a tag the tenant already holds", async () => {
    expect(await refused(api.post("/admin/locales",
      {locale:"en-US", name:"Renamed English"}, adminHeaders))).toEqual(409)
    const held = (await api.get("/admin/locales/en-US", adminHeaders)).data.locale
    expect(held.name).toEqual("English (United States)")
  })

  it("refuses a tag that is not in its canonical spelling", async () => {
    const malformed = ["qzz-latn-901","Qzz-Latn-902","qzzz-Latn-903","qzz-Latn-9044",
      "qzz-Latn-CAI","qzz_Latr_905","qzz-Latn-906-x"]
    for (const locale of malformed) {
      expect(await refused(api.post("/admin/locales", {locale, name:"Malformed"}, adminHeaders)))
        .toEqual(400)
      expect(await lookup(locale)).toEqual(404)
    }
  })

  it("refuses a registration body that is not the tag and its label", async () => {
    const locale = await claim()
    for (const body of [{locale, default:true}, {locale, name:"   "},
      {locale, name:"x".repeat(129)}, {lang:locale}, {locale:1}]) {
      expect(await refused(api.post("/admin/locales", body, adminHeaders))).toEqual(400)
    }
    expect(await listed(locale)).toEqual(0)
    expect(await lookup(locale)).toEqual(404)
  })

  it("refuses list selectors it does not know and pages the ones it does", async () => {
    for (const query of ["code=QZZ","code=qzz-latn-901","q=","limit=1001","offset=1000001",
      "pricing_locale=1","code=en-US&code=en-US","fields=bogus","order=bogus"]) {
      expect(await refused(api.get("/admin/locales?"+query, adminHeaders))).toEqual(400)
    }
    const {data} = await api.get("/admin/locales?limit=2&offset=1&fields=code", adminHeaders)
    expect(data.locales).toHaveLength(2)
    expect(data.limit).toEqual(2)
    expect(data.offset).toEqual(1)
    expect(Object.keys(data.locales[0])).toEqual(["code"])
    expect(data.count).toBeGreaterThanOrEqual(45)
  })

  it("keeps a registered tag out of Store results until the store lists it", async () => {
    // es-ES is registered by the setup guard above but left out of the store's supported_locales.
    expect(await lookup("es-ES")).toEqual(200)
    expect(await storeTags()).toEqual(supported)

    await attach([...supported, "es-ES"])
    const shown = (await api.get("/store/locales", storeHeaders)).data.locales
    expect(shown.map(locale => locale.code)).toEqual([...supported, "es-ES"])
    expect(Object.keys(shown.at(-1)).sort()).toEqual(["code","name"])

    await attach(supported)
    expect(await storeTags()).toEqual(supported)
  })
})
