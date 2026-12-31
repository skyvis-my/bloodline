// Native Admin translatable-field settings, run against directories()[0] (the native/market server)
// only. The reference Medusa server at index 1 is never touched by this suite.
//
// Invoke the settings pair in this exact order:
//   node --test --test-concurrency=1 native/settings/translation.test.mjs native/settings/translation-settings.test.mjs
// from examples/commerce/upstream with MARKET_BASE, FIXTURE and COMMERCE_SUBJECT=native, which is the
// pair examples/commerce/run.sh:280 globs for `sh run.sh native contracts settings` but in the other
// order. The order is inherited, not cosmetic: upstream/run.sh:57-58 defers this suite behind the
// translation API suite with "Settings tests clear Medusa's default translatable fields. Run them after
// the translation API suite, which needs the original defaults." This file is the suite that clears
// them: every batch body below starts from an emptied settings document, and the entities and
// statistics reads in ./translation.test.mjs project whatever field lists are filed at the time they
// run. That is also why after() re-files the snapshot before() took rather than leaving the table
// emptied: re-running the whole settings directory has to start from the document the server handed
// over, and the API suite has to read the field lists the server accepts, not the ones this file filed.
//
// The thirteen bodies in ./settings-batch-cases.mjs and the two in ./settings-reads-cases.mjs are
// byte-exact integration-tests/http/__tests__/translation/admin/translation-settings.spec.ts:52-598 of
// Medusa v2.25.6 (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9, recorded in ../../sources.json);
// together they are every range ../../parity/translation-settings/ranges.json pins, verified against the
// clone by ./source-check.mjs and recorded in the matching .ranges.json files. Two native readings make
// them all portable: a setting's HTTP `id` is the entity type itself rather than a generated trset_ row
// id (native/admin/pricing/locales.sql:458), and the create lane refuses an empty field list because the
// shared values helper needs one to eight non-blank names (native/admin/pricing/locales.sql:288-296), so
// the rows the reads below expect are filed with a real list and retired with is_active:false.
//
// The accepted vocabulary itself is not seeded in this profile: prototype/medusa/schema.sql:1907-1915
// declares public.translation_settings and files no rows, and neither native/sql nor native/seed.sql
// inserts one. What the server accepts is the registry at native/admin/pricing/locales.sql:432-444, the
// same eight kinds and field lists admin/localization/localecfg.blood:433-442 uses to write the 400
// message the rejection bodies below read. The "default translatable field list" this suite therefore
// reads and restores is that registry plus whatever rows it finds, snapshotted in before().
//
// Boundary: the translation records these field lists gate belong to ./translation.test.mjs, the locale
// catalogue to ./locale.test.mjs, and the store document to ./store-settings.test.mjs. This suite writes
// only settings rows it deletes again, one fr-FR category record it deletes again, and one locale tag it
// leaves registered on purpose, since ./locale.test.mjs owns the catalogue and a locale has no
// registration the Commerce routes undo.
import {after, before, beforeEach, describe, it} from "node:test"
import assert from "node:assert/strict"
import {expect} from "expect"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases as settingsBatch} from "./settings-batch-cases.mjs"
import {cases as settingsReads} from "./settings-reads-cases.mjs"

const [{api, adminHeaders}] = directories()

// The accepted vocabulary, as the route reads it.
const registry = {
  product:["title"], product_variant:["title","material"], product_collection:["title"],
  product_category:["name","description"], collection:["name"], category:["name","description"],
  campaign:["title"], region:["name"],
}

// Translations this suite files, listed as reference/reference_id so the clear below never reaches a
// row ./translation.test.mjs owns.
const owned = new Set(["category/pcat_drinks"])

const refused = async call => (await call.catch(error => error.response ?? {status:0})).status
const lookup = async code => (await api.get("/admin/locales/" + code,
  {...adminHeaders, validateStatus: status => status===200 || status===404})).status
const chunks = (list, size) =>
  Array.from({length:Math.ceil(list.length/size)}, (_, i) => list.slice(i*size, (i+1)*size))

describe("native Admin translation settings", () => {
  let found = {}
  let baseline = []

  const document = async () => (await api.get("/admin/translations/settings", adminHeaders))
    .data.translation_settings
  // The settings batch lane takes at most eight entries per request
  // (native/admin/pricing/locales.sql:514), and a delete names the entity type.
  const reset = async () => {
    for (const group of chunks(Object.keys(await document()), 8)) {
      await api.post("/admin/translations/settings/batch", {delete:group}, adminHeaders)
    }
    expect(await document()).toEqual({})
  }
  const file = async entries => (await api.post("/admin/translations/settings/batch",
    {create:entries.map(({entity_type, fields, is_active}) =>
      ({entity_type, fields, is_active}))}, adminHeaders)).data
  // An inactive snapshot row cannot be re-filed exactly: the listing hides its active list
  // (native/admin/pricing/locales.sql:454-456), so only rows carrying a field go back, which is every
  // row this profile can hand over.
  const restore = async () => {
    for (const group of chunks(baseline.filter(row => row.is_active && row.fields.length)
      .map(({id, fields, is_active}) => ({entity_type:id, fields, is_active})), 8)) {
      await api.post("/admin/translations/settings/batch", {create:group}, adminHeaders)
    }
  }
  const clearTranslations = async () => {
    const {data} = await api.get("/admin/translations?limit=100", adminHeaders)
    const ids = (data.translations ?? [])
      .filter(one => owned.has(one.reference + "/" + one.reference_id)).map(({id}) => id)
    for (const group of chunks(ids, 32)) {
      await api.post("/admin/translations/batch", {delete:group}, adminHeaders)
    }
  }
  const listed = async (type, id) => (await api.get("/admin/translations/entities?type=" + type +
    (id === undefined ? "" : "&id=" + id), adminHeaders)).data
  // The create lane refuses a key a live record already carries
  // (native/admin/pricing/translations.sql:110-115), so every gating body rewinds the translation row it
  // files as well as the settings document.
  const open = async () => { await clearTranslations(); await reset() }

  before(async () => {
    // The entities read only shows a locale the tenant has registered
    // (native/admin/pricing/locales.sql:678), and this profile seeds no catalogue.
    if (await lookup("fr-FR") === 404) {
      await api.post("/admin/locales", {locale:"fr-FR", name:"French (France)"}, adminHeaders)
    }
    found = await document()
    baseline = Object.values(found)
  })

  after(async () => {
    await reset()
    await restore()
    expect(await document()).toEqual(found)
    await clearTranslations()
  })

  describe("upstream batch lanes", () => {
    beforeEach(reset)
    settingsBatch({api, adminHeaders})
  })

  describe("upstream field document reads", () => {
    beforeEach(async () => {
      await reset()
      await file([
        {entity_type:"product_variant", fields:["title"], is_active:true},
        {entity_type:"product_category", fields:["name","description"], is_active:true},
        {entity_type:"product_collection", fields:["title"], is_active:false},
      ])
    })
    settingsReads({api, adminHeaders})
  })

  describe("gating the seeded rows", () => {
    beforeEach(open)

    it("reads the accepted translatable field list from the registry", async () => {
      const {created} = await file(Object.entries(registry)
        .map(([entity_type, fields]) => ({entity_type, fields, is_active:true})))
      expect(created).toHaveLength(8)
      const shown = await document()
      expect(Object.keys(shown).sort()).toEqual(Object.keys(registry).sort())
      for (const [entity_type, fields] of Object.entries(registry)) {
        expect(shown[entity_type]).toEqual({
          id:entity_type, fields, inactive_fields:[], is_active:true,
        })
      }
      // A retired kind reports its whole registry list as inactive and hides the stored field list.
      await api.post("/admin/translations/settings/batch",
        {update:[{id:"region", is_active:false}]}, adminHeaders)
      expect((await document()).region)
        .toEqual({id:"region", fields:[], inactive_fields:["name"], is_active:false})
    })

    it("refuses a field the registry does not carry without writing anything", async () => {
      const error = await api.post("/admin/translations/settings/batch",
        {create:[{entity_type:"product_variant", fields:["title","sku"]}]},
        adminHeaders).catch(reason => reason)
      expect(error.response.status).toEqual(400)
      // The route names both the kind and the member it turned down
      // (admin/localization/localecfg.blood:383-430, served at admin/server.blood:490).
      expect(error.response.data.message).toContain("product_variant")
      expect(error.response.data.message).toContain("sku")
      expect(await document()).toEqual({})
      expect(await refused(api.post("/admin/translations/settings/batch",
        {create:[{entity_type:"product_variant", fields:[]}]}, adminHeaders))).toEqual(400)
    })

    it("translates a field once the settings allow it", async () => {
      await file([{entity_type:"category", fields:["name"], is_active:true}])
      const {created} = (await api.post("/admin/translations/batch", {create:[
        {reference:"category", reference_id:"pcat_drinks", locale_code:"fr-FR",
          translations:{name:"Boissons fraîches", description:"Thés et infusions"}},
      ]}, adminHeaders)).data
      expect(created[0].id).toEqual("trans_category-pcat_drinks--fr-fr")
      const page = await listed("category", "pcat_drinks")
      // One category belongs to this tenant, and the read projects the allowed list only.
      expect(page).toEqual({count:1, offset:0, limit:20, data:[expect.objectContaining({
        id:"pcat_drinks", name:"Drinks",
      })]})
      expect(Object.keys(page.data[0]).sort()).toEqual(["id","name","translations"])
      // Each entry is the translated map on its own, unlabeled and ordered by locale code
      // (native/admin/pricing/locales.sql:671-681), and it carries the allowed field alone even though
      // the stored record holds both.
      expect(page.data[0].translations).toEqual([{name:"Boissons fraîches"}])

      const {data} = await api.post("/admin/translations/settings/batch",
        {update:[{id:"category", fields:["name","description"]}]}, adminHeaders)
      expect(data.updated[0]).toEqual(expect.objectContaining({
        id:"category", entity_type:"category", fields:["name","description"], is_active:true,
      }))
      const widened = await listed("category", "pcat_drinks")
      expect(Object.keys(widened.data[0]).sort()).toEqual(["description","id","name","translations"])
      expect(widened.data[0].translations).toEqual([{description:"Thés et infusions",
        name:"Boissons fraîches"}])
    })

    it("stops translating a field the settings drop, and a retired kind entirely", async () => {
      await file([{entity_type:"category", fields:["name","description"], is_active:true}])
      await api.post("/admin/translations/batch", {create:[
        {reference:"category", reference_id:"pcat_drinks", locale_code:"fr-FR",
          translations:{name:"Boissons fraîches", description:"Thés et infusions"}},
      ]}, adminHeaders)
      expect((await listed("category", "pcat_drinks")).data[0].translations)
        .toEqual([{description:"Thés et infusions", name:"Boissons fraîches"}])

      await api.post("/admin/translations/settings/batch",
        {update:[{id:"category", fields:["name"]}]}, adminHeaders)
      const narrowed = await listed("category", "pcat_drinks")
      expect(Object.keys(narrowed.data[0]).sort()).toEqual(["id","name","translations"])
      expect(narrowed.data[0].translations).toEqual([{name:"Boissons fraîches"}])
      // Dropping the field retires it from the read; the text stays in the stored record, so allowing
      // it again needs no new translation. The update lane moves the removed name into the retired list
      // (native/admin/pricing/locales.sql:568-576).
      expect((await api.get("/admin/translations/trans_category-pcat_drinks--fr-fr", adminHeaders))
        .data.translation.translations).toEqual({description:"Thés et infusions", name:"Boissons fraîches"})
      expect((await document()).category).toEqual({
        id:"category", fields:["name"], inactive_fields:["description"], is_active:true,
      })

      await api.post("/admin/translations/settings/batch",
        {update:[{id:"category", is_active:false}]}, adminHeaders)
      // An inactive kind has no active list at all, so the read answers the empty page rather than
      // projecting the stored fields (native/admin/pricing/locales.sql:631-636, :666).
      expect(await listed("category")).toEqual({data:[], count:0, offset:0, limit:20})
      expect(await listed("category", "pcat_drinks")).toEqual({data:[], count:0, offset:0, limit:20})
      // A kind the registry has no rows for answers the empty page before paging is even reported
      // (native/admin/pricing/locales.sql:660), which is not the same document as a retired kind.
      expect(await listed("unknown_kind")).toEqual({data:[], count:0})
    })

    it("counts coverage against the allowed fields", async () => {
      await file([{entity_type:"category", fields:["name","description"], is_active:true}])
      await api.post("/admin/translations/batch", {create:[
        {reference:"category", reference_id:"pcat_drinks", locale_code:"fr-FR",
          translations:{name:"Boissons fraîches"}},
      ]}, adminHeaders)
      const {count: rows} = await listed("category")
      assert.ok(rows >= 1, "the fixture files no category for this tenant")
      const expected = rows * 2
      const {data} = await api.get(
        "/admin/translations/statistics?entity_types=category&locales=fr-FR", adminHeaders)
      // Every category owes one cell per allowed field, and only the stored name is filled.
      expect(data.category).toEqual({
        expected, translated:1, missing:expected - 1,
        by_locale:{"fr-FR":{expected, translated:1, missing:expected - 1}},
      })
      expect(data.statistics["fr-FR"].category).toEqual({
        total:expected, translated:1, missing:expected - 1,
        coverage:Math.round(100 * 1 / expected * 100) / 100,
      })
      // Retiring the kind removes the rows it owed, which is why the API suite's reads run first.
      await api.post("/admin/translations/settings/batch",
        {update:[{id:"category", is_active:false}]}, adminHeaders)
      expect((await api.get(
        "/admin/translations/statistics?entity_types=category&locales=fr-FR", adminHeaders))
        .data.category).toEqual({
        expected:0, translated:0, missing:0, by_locale:{"fr-FR":{expected:0, translated:0, missing:0}},
      })
    })

    it("restores the document it was handed", async () => {
      // The same routine after() runs, exercised here so a lossy restore is a failure rather than a
      // surprise for whichever suite reads the settings document next.
      await reset()
      await file(Object.entries(registry).map(([entity_type, fields]) => ({entity_type, fields})))
      expect(Object.keys(await document())).toHaveLength(8)
      await reset()
      await restore()
      expect(await document()).toEqual(found)
    })
  })
})
