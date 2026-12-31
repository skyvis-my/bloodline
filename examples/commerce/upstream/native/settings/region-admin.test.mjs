// Native Admin region settings, run against directories()[0] (the native/market server) only.
// The reference Medusa server at index 1 is never touched by this suite.
//
// This suite needs no extra environment of its own: it is a plain Admin HTTP suite, run as
// node --test --test-concurrency=1 native/settings/region-admin.test.mjs with MARKET_BASE, FIXTURE
// and COMMERCE_SUBJECT=native, and every route it calls is one the native server always mounts
// (examples/commerce/admin/operations.blood:685-694). Note that upstream/run.sh:17 already exports
// MARKET_REGION_SUITE=1 for its own "region-admin" argument, which runs the reference-side adapter
// at regions/region-module.test.mjs plus regions/region-admin.mjs (upstream/run.sh:77); that name
// collision is a wiring decision for whoever folds this slice into the runner, not a dependency of
// this file.
//
// Boundary with native/payment-regions.test.mjs: that suite pins
// integration-tests/http/__tests__/payment-collection/store/payment-session-region.spec.ts and
// asks which provider a *shopper* may pick at checkout, so it reads /store/regions and opens
// payment sessions against a region's currency. Nothing here touches a store route, a cart or a
// payment session: this suite only writes and re-reads the Admin region document, including the
// payment_providers link set as an Admin registry field. Both suites create their own regions and
// delete only the ids they made.
//
// Why regions/admin-regions.mjs is not imported even though it is already pinned and verified: two
// of its nine bodies compare the whole listing with toEqual against exactly the two fixture regions
// ("should list regions", "should list the regions with q and order params"), and upstream/README.md
// records that the paired runner therefore needs its own disposable server pair. The native
// settings slices share one long-lived database with the other native suites, which register their
// own admin regions through the same POST /admin/regions, so an exact-two comparison cannot hold
// here, and "us" is already claimed by the seeded store region (upstream/README.md:86-89), so the
// countries used below are obscure catalog codes instead. The cases below therefore reproduce that
// contract scoped to ids this suite created, from
// integration-tests/http/__tests__/region/admin/region.spec.ts:91-103 (detail),
// 105-115 (not_found body), 119-137 (create), 139-164 and 207-243 (tax inclusivity through
// /admin/price-preferences), 166-183 (country claim message) and 187-205 (update name and currency),
// plus integration-tests/modules/__tests__/regions/admin/regions.spec.ts:31-101 and 134-281.
import {after, describe, it} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases as createValidation} from "./region-admin-cases.mjs"

const [{api, adminHeaders}] = directories()
const path = "/admin/regions"
const created = []

async function create(body) {
  const {status, data} = await api.post(path, body, adminHeaders)
  assert.equal(status, 200, JSON.stringify(body))
  assert.ok(data?.region?.id, "the native create reply carries the document in a region member")
  created.push(data.region.id)
  return data.region
}

const read = id => api.get(path + "/" + id, adminHeaders)
const patch = async (id, body) => (await api.post(path + "/" + id, body, adminHeaders)).data.region
const search = async (needle, extra = "") =>
  (await api.get(path + "?q=" + encodeURIComponent(needle) + extra, adminHeaders)).data
const codes = region => (region?.countries ?? []).map(country => country.iso_2)
const providers = region => (region?.payment_providers ?? []).map(provider => provider.id)
const preferences = async id =>
  (await api.get("/admin/price-preferences?attribute=region_id&value=" + id, adminHeaders))
    .data.price_preferences

describe("native admin region settings", () => {
  after(async () => {
    for (const id of created.slice().reverse()) {
      await api.delete(path + "/" + id, adminHeaders).catch(() => {})
    }
  })

  // Names are prefixed so that every count below is scoped to this suite: the native listing filters
  // by substring on the name (regionsadmin.blood:132) and the database is shared with the other
  // native slices, which is also why the countries used here are obscure rather than "us"/"ca".
  const tag = "Settingsregionadmin"

  describe("pinned upstream create validation", () => {
    createValidation({api, adminHeaders})
  })

  it("creates a region with a currency and reports the admin document", async () => {
    const region = await create({name: tag + " Create", currency_code: "USD", automatic_taxes: false})
    assert.match(region.id, /^reg_/)
    assert.equal(region.name, tag + " Create")
    // The native write path folds the code into the three-letter column (regionsadmin.blood:168,185).
    // Upstream's own create bodies only send lowercase
    // (integration-tests/http/__tests__/region/admin/region.spec.ts:119-137), so the fold is
    // exercised from the native side only.
    assert.equal(region.currency_code, "usd")
    assert.equal(region.currency, "usd")
    assert.equal(region.automatic_taxes, false, "the member is read, not defaulted to true")
    assert.equal(region.tax_bps, 0)
    assert.deepEqual(codes(region), [])
    assert.deepEqual(providers(region), [])
    assert.equal(typeof region.created_at, "string")
    // Gap, not a passing assertion: the native document has no metadata member
    // (admin/migrations/99/99_country_catalog.sql:266-281 projects market.regions columns only),
    // while integration-tests/modules/__tests__/regions/admin/regions.spec.ts:31-101 round-trips
    // metadata: {foo: "bar"} on create and again on update. The same body then reads deleted_at
    // through service.retrieveRegion(id, {withDeleted: true}) (modules regions.spec.ts:92-100),
    // which needs container access this HTTP suite does not have; the native delete is a hard
    // remove, so there is nothing to read back (see the delete case).
    assert.equal(region.metadata, undefined)
    assert.equal(region.deleted_at, undefined)
    // Tax inclusivity is not a region column on either side of this pair: the native registry files
    // it as a market.tax_preferences row (regionsadmin.blood:92-101), which the delete case below
    // reads back through /admin/price-preferences.
    assert.equal(region.is_tax_inclusive, undefined)
    const {status, data} = await read(region.id)
    assert.equal(status, 200)
    assert.deepEqual(data.region, region, "create and detail render the same document")
  })

  it("refuses a currency the catalog does not carry", async () => {
    const err = await api.post(path, {name: tag + " No Coin", currency_code: "zzz"}, adminHeaders)
      .catch(error => error)
    assert.equal(err.response?.status, 400)
    assert.equal(err.response?.data?.error, "invalid")
    assert.equal((await search(tag + " no coin")).count, 0, "a refused create writes nothing")
  })

  it("refuses metadata on create, which upstream stores on the region", async () => {
    const err = await api.post(path,
      {name: tag + " Tagged", currency_code: "usd", metadata: {flag: true}}, adminHeaders)
      .catch(error => error)
    // Gap: only the six declared members are read (regionsadmin.blood:167,176), so the extra
    // member is refused instead of persisted; upstream accepts and returns it
    // (modules regions.spec.ts:31-101).
    assert.equal(err.response?.status, 400)
    assert.equal((await search(tag + " tagged")).count, 0)
  })

  it("lists the search window and keeps the total when it pages", async () => {
    const atlas = await create({name: tag + " Page Atlas", currency_code: "usd"})
    const boreal = await create({name: tag + " Page Boreal", currency_code: "eur"})
    const first = await search(tag + " page")
    assert.deepEqual(first.regions.map(region => region.id).sort(), [atlas.id, boreal.id].sort())
    // critical.page answers the whole envelope, upstream's {regions, count, offset, limit}
    // (extensions/critical/runtime/responses/pagination.blood:52-58); the default width is 50 and
    // the order is created_at then id (regionsadmin.blood:105-133).
    assert.equal(first.count, 2)
    assert.equal(first.limit, 50)
    assert.equal(first.offset, 0)
    const second = await search(tag + " page", "&limit=1&offset=1")
    assert.equal(second.count, 2, "the total is counted before the window cuts")
    assert.equal(second.limit, 1)
    assert.equal(second.regions.length, 1)
    const past = await search(tag + " page", "&limit=1&offset=2")
    assert.equal(past.count, 2)
    assert.deepEqual(past.regions, [])
    // min_limit is 0 for this route (regionsadmin.blood:111-118), so an empty window is legal and
    // still answers the total it stepped over.
    const closed = await search(tag + " page", "&limit=0")
    assert.deepEqual(closed.regions, [])
    assert.equal(closed.count, 2)
    assert.equal(closed.limit, 0)
    assert.equal((await search(tag + " absent")).count, 0)
  })

  it("orders the filtered list by currency and by name", async () => {
    const currency = await search(tag + " page", "&order=-currency_code")
    assert.deepEqual(currency.regions.map(region => region.currency_code), ["usd", "eur"])
    const named = await search(tag + " page", "&order=name")
    assert.deepEqual(named.regions.map(region => region.name),
      [tag + " Page Atlas", tag + " Page Boreal"], "the unique id keeps the tie stable")
    // The same descending currency key upstream pairs with q at
    // region/admin/region.spec.ts:69-87; created_at and name are the other listed fields.
    const dated = await search(tag + " page", "&order=created_at")
    assert.deepEqual(dated.regions.map(region => region.name),
      [tag + " Page Atlas", tag + " Page Boreal"])
  })

  it("refuses query members and order fields the Admin listing does not own", async () => {
    for (const query of ["?fields=id,name", "?bogus=1", "?q=", "?q=a&q=b", "?order=secret",
      "?order=", "?limit=2000", "?limit=-1"]) {
      const err = await api.get(path + query, adminHeaders).catch(error => error)
      assert.equal(err.response?.status, 400, query)
      assert.equal(err.response?.data?.error, "invalid", query)
    }
  })

  it("answers the unfiltered listing with the page envelope only", async () => {
    const {status, data} = await api.get(path, adminHeaders)
    assert.equal(status, 200)
    assert.ok(Array.isArray(data.regions))
    assert.equal(typeof data.count, "number")
    assert.equal(typeof data.limit, "number")
    assert.equal(typeof data.offset, "number")
    // GAP: the region listing filters with a bare strpos and has no empty-needle branch
    // (regionsadmin.blood:132), unlike the sibling listings at channels.blood:150,
    // stores.blood:313 and inventory.blood:50. A bare GET /admin/regions therefore reports no rows
    // even though the tenant has regions, so the whole-list bodies at
    // region/admin/region.spec.ts:47-67 and the unfiltered listing in
    // integration-tests/modules/__tests__/regions/admin/regions.spec.ts:341-443 cannot be replayed.
    // This case pins the envelope shape only; it does not accept the empty answer as the contract.
  })

  it("reads the detail document and refuses field selection", async () => {
    const region = await create({name: tag + " Detail", currency_code: "gbp", countries: ["va"]})
    const {status, data} = await read(region.id)
    assert.equal(status, 200)
    assert.deepEqual(data.region.id, region.id)
    assert.deepEqual(codes(data.region), ["va"])
    assert.equal(data.region.name, tag + " Detail")
    assert.equal(data.region.currency_code, "gbp")
    // The legacy single-country column is nullable in market.regions (migrations
    // admin/migrations/94-96/96_region_providers.sql:1) and the Admin write path never fills it
    // (regionsadmin.blood:183-187), so the detail document reports it as null while countries
    // carries the real links.
    assert.equal(data.region.country_code, null)
    assert.equal(data.region.deleted_at, undefined)
    // Gap: GET /admin/regions/{id} is declared with an empty query (operations.blood:687-688), so
    // admission turns any ?fields= into a 404 (admission.blood:50) instead of narrowing the
    // document the way integration-tests/modules/__tests__/regions/admin/regions.spec.ts:103-132
    // asks for with ?fields=*payment_providers.
    const err = await api.get(path + "/" + region.id + "?fields=id,name", adminHeaders)
      .catch(error => error)
    assert.equal(err.response?.status, 404)
    assert.equal(err.response?.data?.error, "missing")
    assert.equal(err.response?.data?.message, "Resource not found")
  })

  it("answers 404 with the upstream not_found body for an unknown region", async () => {
    // Same status, type and message as region/admin/region.spec.ts:105-115, which is the one
    // upstream Admin region body the native route reproduces word for word (server.blood:547).
    const err = await read("reg_absent_native").catch(error => error)
    assert.equal(err.response?.status, 404)
    assert.equal(err.response?.data?.type, "not_found")
    assert.equal(err.response?.data?.message, "Region with id: reg_absent_native not found")
  })

  it("updates the name and the currency of a region", async () => {
    const region = await create({name: tag + " Before", currency_code: "gbp"})
    const moved = await patch(region.id, {name: tag + " After", currency_code: "USD"})
    assert.equal(moved.id, region.id)
    assert.equal(moved.name, tag + " After")
    assert.equal(moved.currency_code, "usd")
    assert.equal(moved.currency, "usd")
    assert.deepEqual(await (await read(region.id)).data.region, moved, "the patch persisted")
    // Gap: the update handler fails .Missing when no row matches (regionsadmin.blood:209), and only
    // GET /admin/regions/{id} is mapped to the upstream message (admin/server.blood:547), so an
    // unknown id on POST answers the generic 404 problem body instead of naming the region. No
    // upstream Admin body pins that response, so this is a native shape note, not a parity claim.
    const err = await api.post(path + "/reg_absent_native", {name: tag + " Ghost"}, adminHeaders)
      .catch(error => error)
    assert.equal(err.response?.status, 404)
    assert.equal(err.response?.data?.error, "missing")
    assert.equal(err.response?.data?.message, "Resource not found")
    assert.equal(err.response?.data?.type, undefined)
    const refused = await api.post(path + "/" + region.id, {foo: "bar"}, adminHeaders)
      .catch(error => error)
    assert.equal(refused.response?.status, 400)
    assert.equal((await read(region.id)).data.region.name, tag + " After")
  })

  it("adds countries, releases them and keeps one owner per country", async () => {
    const home = await create({name: tag + " Home", currency_code: "usd", countries: ["va", "hm"]})
    assert.deepEqual(codes(home), ["hm", "va"], "the document orders the links by iso_2")
    // A country belongs to one region at a time: the claim is refused and the whole request rolls
    // back (regionsadmin.blood:219-237 -> country_error -> invalid_data -> 400), and the message is
    // word for word the one region/admin/region.spec.ts:166-183 expects for a taken country.
    const rival = await api.post(path,
      {name: tag + " Rival", currency_code: "usd", countries: ["hm"]}, adminHeaders)
      .catch(error => error)
    assert.equal(rival.response?.status, 400)
    assert.equal(rival.response?.data?.type, "invalid_data")
    assert.equal(rival.response?.data?.message,
      'Countries with codes: "hm" are already assigned to a region')
    assert.equal((await search(tag + " rival")).count, 0, "the refused claim wrote nothing")
    const twice = await api.post(path + "/" + home.id, {countries: ["va", "va"]}, adminHeaders)
      .catch(error => error)
    assert.equal(twice.response?.status, 400)
    const unknown = await api.post(path + "/" + home.id, {countries: ["zz"]}, adminHeaders)
      .catch(error => error)
    assert.equal(unknown.response?.status, 400)
    assert.equal(unknown.response?.data?.message, 'Countries with codes: "zz" do not exist')
    assert.deepEqual(codes((await read(home.id)).data.region), ["hm", "va"],
      "a refusal changes nothing")
    // Patching a shorter list releases the omitted links (extensions/critical/runtime/commands/
    // operations.blood:453-455), and a freed country is then claimable by another region;
    // market.region_countries only cascades when the region row itself goes (98_admin_regions.sql:7).
    const released = await patch(home.id, {countries: ["va"]})
    assert.deepEqual(codes(released), ["va"])
    const adopter = await create({name: tag + " Adopter", currency_code: "usd", countries: ["hm"]})
    assert.deepEqual(codes(adopter), ["hm"])
    assert.deepEqual(codes((await read(home.id)).data.region), ["va"])
  })

  it("enables, replaces, omits and clears payment providers on a region", async () => {
    const region = await create({name: tag + " Pay", currency_code: "usd",
      payment_providers: ["pp_system_default"]})
    assert.deepEqual(providers(region), ["pp_system_default"])
    const widened = await patch(region.id, {payment_providers: ["offline", "pp_system_default"]})
    assert.deepEqual(providers(widened), ["offline", "pp_system_default"])
    // Omitting the member keeps the link set (regionsadmin.blood:239-252 applies it only when
    // present), exactly as modules regions.spec.ts:134-281 asserts for a name-only patch.
    const renamed = await patch(region.id, {name: tag + " Pay Two"})
    assert.equal(renamed.name, tag + " Pay Two")
    assert.deepEqual(providers(renamed), ["offline", "pp_system_default"])
    const cleared = await patch(region.id, {payment_providers: []})
    assert.deepEqual(providers(cleared), [])
    // Gap: the native allowlist is offline, pp_system_default and pp_pending-auth_pending-auth
    // (regionsadmin.blood:245 and the column CHECK at 96_region_providers.sql:5), so a provider
    // upstream uses (pp_system_default_2, modules
    // regions.spec.ts:134-281) and one it looks up as unknown (modules regions.spec.ts:283-309,
    // 404) are both refused here with 400 before any installation check.
    for (const id of ["pp_system_default_2", "pp_stripe_stripe"]) {
      const err = await api.post(path + "/" + region.id, {payment_providers: [id]}, adminHeaders)
        .catch(error => error)
      assert.equal(err.response?.status, 400, id)
    }
    assert.deepEqual(providers((await read(region.id)).data.region), [])
    const repeated = await api.post(path + "/" + region.id,
      {payment_providers: ["offline", "offline"]}, adminHeaders).catch(error => error)
    assert.equal(repeated.response?.status, 400)
  })

  it("deletes a region and releases its country, preference and id", async () => {
    const region = await create({name: tag + " Doomed", currency_code: "usd", countries: ["pn"],
      payment_providers: ["pp_system_default"], is_tax_inclusive: true})
    const listed = await preferences(region.id)
    assert.equal(listed.length, 1, "one region_id row holds the flag")
    assert.equal(listed[0].attribute, "region_id")
    assert.equal(listed[0].value, region.id)
    assert.equal(listed[0].is_tax_inclusive, true)
    const {status, data} = await api.delete(path + "/" + region.id, adminHeaders)
    assert.equal(status, 200)
    // Gap: the native tombstone is wrapped in a region member and carries the name, country and
    // currency (regionsadmin.blood:284-290), while upstream answers a flat
    // {id, object: "region", deleted: true} (modules regions.spec.ts:86-90). The delete is a hard
    // remove, so there is no deleted_at row to read back.
    assert.equal(data.region.id, region.id)
    assert.equal(data.region.deleted, true)
    assert.equal(data.object, undefined)
    const gone = await read(region.id).catch(error => error)
    assert.equal(gone.response?.status, 404)
    assert.equal(gone.response?.data?.type, "not_found")
    const again = await api.delete(path + "/" + region.id, adminHeaders).catch(error => error)
    assert.equal(again.response?.status, 404)
    assert.equal(again.response?.data?.error, "missing")
    assert.deepEqual(await preferences(region.id), [],
      "market.remove_region_preference clears the flag with the row (98_admin_regions.sql:18-25)")
    const freed = await create({name: tag + " Reclaim", currency_code: "usd", countries: ["pn"]})
    assert.deepEqual(codes(freed), ["pn"], "the deleted region released its country")
    assert.equal((await search(tag + " doomed")).count, 0)
  })

  it("clears every region this suite made", async () => {
    // The delete is a hard remove, so the filtered listing is empty again once the tracked ids are
    // gone; the after() hook repeats the same deletes for any id left by a failed case.
    for (const id of created.splice(0).reverse()) {
      const gone = await api.delete(path + "/" + id, adminHeaders).catch(error => error)
      assert.ok(gone.response?.status === 200 || gone.response?.status === 404, id)
    }
    const emptied = await search(tag)
    assert.deepEqual(emptied.regions, [])
    assert.equal(emptied.count, 0)
  })
})
