// Native Admin translation, run against directories()[0] (the native/market server) only.
// The reference Medusa server at index 1 is never touched by this suite.
//
// Invoke the settings pair in this exact order:
//   node --test --test-concurrency=1 native/settings/translation.test.mjs native/settings/translation-settings.test.mjs
// from examples/commerce/upstream with MARKET_BASE, FIXTURE and COMMERCE_SUBJECT=native, which is the
// pair examples/commerce/run.sh:280 globs for `sh run.sh native contracts settings` but in the other
// order. The order is inherited, not cosmetic: upstream/run.sh:57-58 defers the reference
// translation-settings suite with "Settings tests clear Medusa's default translatable fields. Run them
// after the translation API suite, which needs the original defaults." The native settings suite edits
// the same document, and every entities and statistics read below projects its field lists, so the API
// suite runs first on the settings the server handed over. Both files also restore what they found, so
// a re-run of the whole directory leaves the server as it found it.
//
// The nineteen bodies in ./translation-api-cases.mjs are byte-exact
// integration-tests/http/__tests__/translation/admin/translation.spec.ts:46-734 of Medusa v2.25.6
// (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9, recorded in ../../sources.json), the ranges
// ../../parity/translation/ranges.json already pins and ./translation-api.ranges.json repeats, minus
// translation.spec.ts:936-951 and :953-974. Those two are the only dropped ones because the native
// route answers different shapes rather than different values:
//   * statistics cells sit at statistics.<locale>.<kind> and at a top-level <kind>, not under
//     data.statistics.<kind> (native/admin/pricing/locales.sql:730-743), and
//   * a one-axis scope answers 200 with {"statistics":null} instead of 400
//     (native/admin/pricing/locales.sql:697-699 requires only one of entity_types or locales),
// so the "coverage accessors" and "one axis" bodies below state that behaviour natively.
//
// Everything else the pinned bodies ask for is what the native route already answers: a translation is
// one row per (reference, reference_id, locale) whose `translations` map holds every field, addressed
// over HTTP by the group handle trans_<reference>-<reference_id>--<locale> rather than by the row's
// generated id (native/admin/pricing/translations.sql:15-18, :44-50). That is why `id` in a batch
// response round-trips straight back into the update and delete lanes below.
//
// Boundary: the store settings document belongs to ./store-settings.test.mjs, the locale catalogue and
// its registration rules to ./locale.test.mjs, and the translatable-field document to
// ./translation-settings.test.mjs. This suite only registers the three tags its bodies read, rewinds
// the store's supported_locales list, and deletes only the translation rows it wrote.
import {after, before, beforeEach, describe, it} from "node:test"
import assert from "node:assert/strict"
import {expect} from "expect"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases as translationApi} from "./translation-api-cases.mjs"

const [{api, adminHeaders, storeHeaders}] = directories()

// Same three tags and labels as ../../parity/translation/run.test.mjs:3-4. The native server seeds no
// locale catalogue at boot, so before() registers them through the 404 probe below.
const labels = {"en-US":"English (United States)", "fr-FR":"French (France)", "de-DE":"German (Germany)"}
const locales = Object.keys(labels)

// The Medusa unique index spans (reference, reference_id, field, locale), so the native batch route
// refuses a member whose row key would not fit it (native/admin/pricing/translations.sql:306). These
// two ids sit exactly on either side of that 64-byte boundary for a product title in fr-FR.
const fits = "i" + "x".repeat(43)
const spills = "i" + "x".repeat(45)

// Every reference_id this suite writes: the sentinels the pinned bodies file plus the seeded commerce
// rows the authored bodies below translate. No other native suite posts to /admin/translations, so this
// is the whole ownership set for public.translation, which the Medusa profile seeds empty
// (prototype/medusa/schema.sql is schema-only and native/seed.sql files no translation rows).
const owned = new Set([
  "prod_123", "prod_1", "prod_2", "prod_3", "prod_existing", "prod_to_delete", "prod_new",
  "cat_1", "cat_456", "col_789", "var_456",
  ...Array.from({length:5}, (_, i) => "prod_seed_" + i),
  ...Array.from({length:5}, (_, i) => "prod_frais_" + i),
  "tea", "mug", "variant_tea", "pcol_pantry", "pcat_drinks", fits, spills,
])

const handle = (reference, reference_id, locale) =>
  "trans_" + reference + "-" + reference_id + "--" + locale.toLowerCase()
const refused = async call => (await call.catch(error => error.response ?? {status:0})).status
const lookup = async code => (await api.get("/admin/locales/" + code,
  {...adminHeaders, validateStatus: status => status===200 || status===404})).status
const chunks = (list, size) =>
  Array.from({length:Math.ceil(list.length/size)}, (_, i) => list.slice(i*size, (i+1)*size))

// The batch lane takes at most 32 handles per request (native/admin/pricing/translations.sql:363).
const clear = async () => {
  const {data} = await api.get("/admin/translations?limit=100", adminHeaders)
  const ids = (data.translations ?? []).filter(one => owned.has(one.reference_id)).map(({id}) => id)
  for (const group of chunks(ids, 32)) {
    await api.post("/admin/translations/batch", {delete:group}, adminHeaders)
  }
}

describe("native Admin translation API", () => {
  const store = {}
  let baseline = []

  const attach = async codes => (await api.post("/admin/stores/" + store.id,
    {supported_locales: codes.map(locale_code => ({locale_code}))}, adminHeaders)).data.store
  const served = async () =>
    (await api.get("/store/locales", storeHeaders)).data.locales.map(locale => locale.code)
  const filed = async entries =>
    (await api.post("/admin/translations/batch", {create:entries}, adminHeaders)).data

  before(async () => {
    for (const [locale, name] of Object.entries(labels)) {
      if (await lookup(locale) === 200) continue
      await api.post("/admin/locales", {locale, name}, adminHeaders)
    }
    const {data: {stores}} = await api.get("/admin/stores", adminHeaders)
    assert.ok(stores.length, "the fixture exposes no store")
    // store_demo is the tenant row native/sql/69_support.sql:7-8 seeds; native Commerce routes no
    // DELETE /admin/stores/{id}, so a server that carries no store at all keeps the minted fallback
    // until the disposable cluster goes away, exactly as ./store-settings.test.mjs notes.
    Object.assign(store, stores.find(one => one.id === "store_demo") ?? stores[0])
    baseline = store.supported_locales.map(locale => locale.locale_code)
    expect((await attach(locales)).supported_locales.map(locale => locale.locale_code))
      .toEqual(locales)
    await clear()
  })

  after(async () => {
    await clear()
    await attach(baseline)
    expect(await served()).toEqual([...baseline].sort())
  })

  // Every pinned body counts rows, and the first one asserts the table is empty, so each test starts
  // from the state the fixture handed over instead of from the previous body's rows.
  beforeEach(clear)

  describe("upstream batches and filters", () => translationApi({api, adminHeaders}))

  describe("seeded commerce rows", () => {
    it("upserts a product, its variant, its collection and its category in one batch", async () => {
      const {created, updated, deleted} = (await api.post("/admin/translations/batch", {create:[
        {reference:"product", reference_id:"tea", locale_code:"fr-FR",
          translations:{title:"Thé du matin", description:"Feuilles entières"}},
        {reference:"product_category", reference_id:"pcat_drinks", locale_code:"fr-FR",
          translations:{name:"Boissons"}},
        {reference:"product_collection", reference_id:"pcol_pantry", locale_code:"fr-FR",
          translations:{title:"Garde-manger"}},
        {reference:"product_variant", reference_id:"variant_tea", locale_code:"fr-FR",
          translations:{title:"Thé en vrac"}},
      ]}, adminHeaders)).data
      // Nothing was asked for in the other two lanes, and an unused lane answers empty rather than
      // missing (native/admin/pricing/translations.sql:446).
      expect(updated).toEqual([])
      expect(deleted).toEqual({ids:[], object:"translation", deleted:true})
      expect(created).toHaveLength(4)
      // Members apply in group-handle order (native/admin/pricing/translations.sql:419). Which of
      // product-, product_category- and product_collection- comes first depends on how the store
      // collates the separator against the underscore, so the suite fixes the set here and reads the
      // order where the handles differ by a letter (see the listing body below).
      expect(created.map(one => [one.reference, one.reference_id]).sort()).toEqual([
        ["product","tea"], ["product_category","pcat_drinks"],
        ["product_collection","pcol_pantry"], ["product_variant","variant_tea"],
      ].sort())
      expect(created.find(one => one.reference === "product")).toEqual(expect.objectContaining({
        id:"trans_product-tea--fr-fr", reference:"product", reference_id:"tea", locale_code:"fr-FR",
        translations:{title:"Thé du matin", description:"Feuilles entières"},
      }))
      expect(created.every(one => one.locale_code === "fr-FR")).toBe(true)
    })

    it("reads one record back in the target locale", async () => {
      await filed([
        {reference:"product", reference_id:"tea", locale_code:"fr-FR", translations:{title:"Thé du matin"}},
        {reference:"product", reference_id:"tea", locale_code:"de-DE", translations:{title:"Tee"}},
      ])
      const {data} = await api.get("/admin/translations/trans_product-tea--fr-fr", adminHeaders)
      expect(Object.keys(data.translation).sort())
        .toEqual(["created_at","id","locale_code","reference","reference_id","translations","updated_at"])
      expect(data.translation).toEqual(expect.objectContaining({
        id:"trans_product-tea--fr-fr", reference:"product", reference_id:"tea",
        locale_code:"fr-FR", translations:{title:"Thé du matin"},
      }))
      // The same handle at another locale is another record, and an unfiled locale has no row to read.
      expect((await api.get("/admin/translations/trans_product-tea--de-de", adminHeaders))
        .data.translation.translations).toEqual({title:"Tee"})
      expect(await refused(api.get("/admin/translations/trans_product-tea--es-es", adminHeaders)))
        .toEqual(404)
    })

    it("lists the translation keys a record carries per locale", async () => {
      await filed([
        {reference:"product", reference_id:"mug", locale_code:"fr-FR",
          translations:{title:"Mug", description:"Cérame émaillé"}},
        {reference:"product", reference_id:"mug", locale_code:"de-DE", translations:{title:"Becher"}},
      ])
      const {data} = await api.get("/admin/translations?reference_id=mug", adminHeaders)
      expect(data.count).toEqual(2)
      // Rows order by reference, reference_id, then locale, and one record groups all of a locale's
      // fields into its translations map rather than one row per field.
      expect(data.translations.map(one => [one.locale_code, Object.keys(one.translations).sort()]))
        .toEqual([["de-DE", ["title"]], ["fr-FR", ["description","title"]]])
      expect(await refused(api.get("/admin/translations?reference_id=mug&fields=title", adminHeaders)))
        .toEqual(400)
    })

    it("overwrites an existing translation in place", async () => {
      const group = (await filed([
        {reference:"product", reference_id:"tea", locale_code:"fr-FR",
          translations:{title:"Ancien titre", subtitle:"Ancienne sous-titre"}},
      ])).created[0].id
      const {data} = await api.post("/admin/translations/batch",
        {update:[{id:group, translations:{title:"Nouveau titre"}}]}, adminHeaders)
      expect(data.created).toEqual([])
      expect(data.updated).toHaveLength(1)
      expect(data.updated[0]).toEqual(expect.objectContaining({
        id:group, reference:"product", reference_id:"tea", locale_code:"fr-FR",
        translations:{title:"Nouveau titre"},
      }))
      // The update lane replaces the whole map, so the field that dropped out of the request is gone
      // rather than merged into the stored row (native/admin/pricing/translations.sql:431-435).
      expect((await api.get("/admin/translations/" + group, adminHeaders))
        .data.translation.translations).toEqual({title:"Nouveau titre"})
      expect((await api.get("/admin/translations?reference_id=tea", adminHeaders)).data.count).toEqual(1)
    })

    it("keeps a translated field inside the row key the store indexes", async () => {
      const {data} = await api.post("/admin/translations/batch", {create:[
        {reference:"product", reference_id:fits, locale_code:"fr-FR", translations:{title:"Juste"}},
      ]}, adminHeaders)
      expect(data.created[0].id).toEqual("trans_product-" + fits + "--fr-fr")
      expect((await api.get("/admin/translations?reference_id=" + fits, adminHeaders)).data.count)
        .toEqual(1)
      expect(await refused(api.post("/admin/translations/batch", {create:[
        {reference:"product", reference_id:spills, locale_code:"fr-FR", translations:{title:"Trop long"}},
      ]}, adminHeaders))).toEqual(400)
      expect((await api.get("/admin/translations?reference_id=" + spills, adminHeaders)).data.count)
        .toEqual(0)
    })

    it("answers coverage through the native statistics accessors", async () => {
      // Restates translation.spec.ts:936-951 at the layout the native route answers. A kind the
      // translatable-field registry does not carry has no rows to count, and the cell is reported twice:
      // per kind and inside statistics per locale.
      const {data} = await api.get(
        "/admin/translations/statistics?entity_types=unknown_entity&locales=fr-FR", adminHeaders)
      expect(data.unknown_entity).toEqual({
        expected:0, translated:0, missing:0,
        by_locale:{"fr-FR":{expected:0, translated:0, missing:0}},
      })
      expect(data.statistics["fr-FR"].unknown_entity)
        .toEqual({total:0, translated:0, missing:0, coverage:0})
      expect(await refused(api.get(
        "/admin/translations/statistics?entity_types=product&locales=fr-FR&fields=title",
        adminHeaders))).toEqual(400)
    })

    it("answers a one-axis statistics scope with an empty document", async () => {
      // Upstream rejects a scope that names only one axis (translation.spec.ts:953-974). The native
      // route needs at least one axis and then reports no cells at all for the missing one, so the
      // per-locale document is null rather than an error.
      for (const query of ["entity_types=product", "locales=fr-FR"]) {
        const {data} = await api.get("/admin/translations/statistics?" + query, adminHeaders)
        expect(data.statistics).toBeNull()
        expect(Object.keys(data)).toEqual(["statistics"])
      }
      expect(await refused(api.get("/admin/translations/statistics", adminHeaders))).toEqual(400)
    })

    it("keeps the store's supported locales as the shopper vocabulary", async () => {
      // The Admin document keeps the order the patch attached (native/admin/pricing/stores.sql:319,
      // :517-522), while the bridged storefront list sorts by code (native/sql/69_support.sql:46-56).
      const {data: {stores}} = await api.get("/admin/stores", adminHeaders)
      const found = stores.find(one => one.id === store.id)
      expect(found.supported_locales.map(locale => locale.locale_code)).toEqual(locales)
      const shown = (await api.get("/store/locales", storeHeaders)).data.locales
      expect(shown.map(locale => locale.code)).toEqual([...locales].sort())
      expect(Object.keys(shown[0]).sort()).toEqual(["code","name"])
    })

    it("falls back to the source text for a locale a record has no row in", async () => {
      await filed([
        {reference:"product", reference_id:"tea", locale_code:"fr-FR", translations:{title:"Thé du matin"}},
        {reference:"product_variant", reference_id:"variant_tea", locale_code:"fr-FR",
          translations:{title:"Thé en vrac"}},
      ])
      // A translation never rewrites the source document, so a storefront read for a locale without a
      // row serves the stored values: cart lines coalesce onto the snapshot title
      // (native/sql/19_cart_display.sql:50, :69-71).
      expect((await api.get("/admin/products/tea", adminHeaders)).data.product.title).toEqual("Tea")
      const cart = (await api.post("/store/carts",
        {region_id:"reg_us", locale:"en-US", items:[{variant_id:"variant_tea", quantity:1}]},
        storeHeaders)).data.cart
      expect(cart.locale).toEqual("en-US")
      expect([cart.items[0].title, cart.items[0].product_title, cart.items[0].variant_title])
        .toEqual(["Tea","Tea","Tea"])

      const localized = (await api.post("/store/carts/" + cart.id, {locale:"fr-FR"},
        storeHeaders)).data.cart
      expect([localized.items[0].title, localized.items[0].product_title])
        .toEqual(["Thé du matin","Thé du matin"])
      expect(localized.items[0].variant_title).toEqual("Thé en vrac")

      // de-DE is a locale the store lists, and an unset locale clears the hold; both fall back the same
      // way, and clearing the hold returns the line to the snapshot it was added from.
      for (const locale of ["de-DE", null]) {
        const rewound = (await api.post("/store/carts/" + cart.id, {locale},
          storeHeaders)).data.cart
        expect([rewound.items[0].title, rewound.items[0].variant_title]).toEqual(["Tea","Tea"])
      }
      await api.delete("/store/carts/" + cart.id + "/line-items/" + cart.items[0].id, storeHeaders)
      expect((await api.get("/store/carts/" + cart.id, storeHeaders)).data.cart.items).toEqual([])
    })
  })
})
