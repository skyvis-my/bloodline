// Market-only contract suite for the Admin tax-rate write slice. The three bodies run from
// tax-rate-write-cases.mjs, byte-exact copies of Medusa v2.25.6 (commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9) integration-tests/modules/__tests__/tax/admin/tax.spec.ts
// lines 253-274, 276-385 and 387-434, pinned in tax-rate-write.ranges.json and re-read from the git
// objects by source-check.mjs in this folder.
//
// Directories()[0] only: the Axios client at MARKET_BASE with the demo admin bearer. The Medusa
// reference pair is not used; ../../parity/tax-region runs both servers side by side.
//
// Replacing the per-test database snapshot. Upstream restores the database before each body
// (tax.spec.ts:28), so every body starts on an empty registry. A region is keyed by
// (tenant, country, province_code) with no name to namespace it (prototype/medusa/schema.sql:2706)
// and the pinned bodies spell `us` and `tp_system` literally, so before(sweep), afterEach and
// after(sweep) do the restoring instead: every region an adapter files is deleted with the rates
// under it (schema.sql:2743-2745 cascade), and the sweep clears any `us` row left by another suite.
// Rows carrying a currency are priced destinations sharing the table
// (native/admin/pricing/zones.sql:9-11), so the seeded `home` destination stays put.
//
// Market divergences the adapters carry, and the three they cannot:
//   A. Envelope. A single rate read, create or update answers {taxrate:...} and the delete answers
//      {taxrate:{id,deleted}} (native/admin/pricing/rates.sql:100,166,186), never {tax_rate:...}, so
//      rateBody() re-keys it. The collection read answers both `taxrates` and the Medusa
//      `tax_rates` alias (rates.sql:84-85), so the list reads need no rewrite.
//   B. Refusal text. Market has no default_tax_rate member on a region create at all
//      (native/admin/pricing/zones.sql:183,196), so the first body's 400 is real but quotes the
//      provider rule (admin/server.blood:484 with admin/regions/zones.blood:53-59) or the plain
//      "Invalid request" (admin/server.blood:310,496) instead of "Invalid request: Field
//      'default_tax_rate, code' is required". The refusal is forwarded untouched rather than rewritten,
//      so that body stays red on the message text and green on the 400.
//   C. Author column. Both writers file created_by = the request subject
//      (zones.sql:212-215, rates.sql:156-158) and no document reports it, so the adapter supplies
//      the subject "Bearer admin" binds to (storefront/auth.blood:8) and the before hook proves it
//      through the region list's created_by filter (zones.sql:88). deleted_at is null because a
//      removed row is gone outright (rates.sql:183-184), and `parent` is null because Market expands
//      no relation on a region (zones.sql:13-24).
//   D. Region document. Market answers one document under both `zone` and `tax_region` with members
//      id, name, country, currency, rate, created_at, updated_at, country_code, province_code,
//      provider_id, metadata, parent_id, children (zones.sql:13-24,115), so regionBody() drops
//      the sibling key and the four priced-only members and adds the four the bodies name, reading
//      tax_rates back from GET /admin/tax-rates?tax_region_id= rather than inventing them.
//   E. Rate units and grammar. A rate write takes an integer count of hundredths of a percent,
//      0..10000 (rates.sql:124), where Medusa sends a percentage, and Market assesses it as bps
//      (native/admin/pricing/tax.sql:130), so the adapters scale x100 going in and /100 coming out.
//      POST /admin/tax-rates also requires a client-supplied id and takes exactly
//      id/name/code/country/rate/tax_region_id (rates.sql:113-124), so the adapter mints a
//      `taxrate_<uuid>` id and folds the code, whose grammar is lowercase-only
//      (rates.sql:118), restoring the submitted spelling in the response it builds.
//   F. Rules. `rules` is not a member of a rate write (rates.sql:113), so the adapter files each one
//      with POST /admin/tax-rates/{id}/rules (native/admin/pricing/zones.sql:297-333), which answers
//      the rate's whole rule list, and carries that list onto the document. Market exposes no rule
//      read route at all (ours.txt lists only the rule create and delete), so the list is the one the
//      create answered.
//   G. is_combinable and metadata. The rate document carries neither member (rates.sql:9-14);
//      is_combinable is a schema default the routes never write (schema.sql:1863, rates.sql:3) and
//      metadata holds tenant and external-id bookkeeping (rates.sql:158), so a create reports
//      false and null as the pinned body expects and an update reports them unchanged. The update
//      half of the second body asserts {you: "know it"} and true, so it stays red on those two
//      members; the check below shows Market refusing the members outright.
//   H. Soft delete. The third body reads its deleted rate back with withDeleted. A rate delete is a
//      physical DELETE (rates.sql:183-184), the row stops answering reads (rates.sql:97) and nothing
//      carries a deleted_at, so listTaxRates({withDeleted:true}) reports what the registry really
//      holds, an empty list, and the two closing assertions stay red. The delete envelope itself is
//      re-keyed from {taxrate:{id,deleted}} to {id,object:"tax_rate",deleted}, the only invented
//      member being `object`, which the price-preference and region deletes do carry
//      (rates.sql:360, zones.sql:280).
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {after, afterEach, before, describe, it} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./tax-rate-write-cases.mjs"

const [{api, adminHeaders}] = directories()
const rates = "/admin/tax-rates"
const regions = "/admin/tax-regions"
const installed = "tp_system"
// Divergence C: the subject the admin bearer resolves to, which both writers store as created_by.
const actor = adminHeaders.headers.Authorization.split(" ")[1]
const BPS = 100
const bps = (rate) => Math.round(rate * BPS)
const percent = (rate) => typeof rate === "number" ? rate / BPS : rate
const minted = () => "taxrate_" + randomUUID().replaceAll("-", "")
// A row the previous sweep already removed is a clean sweep, not a failure.
const settled = {...adminHeaders, validateStatus: (status) => status === 200 || status === 404}
const made = {rates: [], regions: []}
const filed = new Map()
const casing = new Map()
const regionDocs = new Map()

// The bare id of a /admin/tax-rates/{id} path, or "" for the collection and any deeper path.
function target(path) {
  if (!path.startsWith(rates + "/")) return ""
  const rest = path.slice(rates.length + 1)
  return rest.includes("/") ? "" : rest
}

async function listed(query) {
  const {data} = await api.get(`${rates}?${query}`, adminHeaders)
  return (data.tax_rates ?? []).map((row) => ({...row, rate: percent(row.rate)}))
}

async function regionDocument(id) {
  if (!regionDocs.has(id)) {
    const {data} = await api.get(`${regions}/${id}`, adminHeaders)
    regionDocs.set(id, data.tax_region)
  }
  return regionDocs.get(id)
}

// Divergences C and D: the thirteen members a Medusa region document names, off the nine Market
// reports plus the rate list read back from the route that actually holds them.
async function regionBody(doc) {
  return {
    id: doc.id,
    country_code: doc.country_code,
    province_code: doc.province_code,
    parent_id: doc.parent_id,
    provider_id: doc.provider_id,
    metadata: doc.metadata,
    children: doc.children,
    created_at: doc.created_at,
    updated_at: doc.updated_at,
    deleted_at: null,
    created_by: actor,
    parent: null,
    tax_rates: await listed(`tax_region_id=${doc.id}`),
  }
}

// Divergences A, C, E, F and G: the fourteen members a Medusa rate document names.
async function rateBody(doc) {
  return {
    id: doc.id,
    code: casing.get(doc.id) ?? doc.code,
    rate: percent(doc.rate),
    name: doc.name,
    is_default: false,
    metadata: null,
    tax_region_id: doc.tax_region_id,
    rules: filed.get(doc.id) ?? [],
    tax_region: doc.tax_region_id ? await regionDocument(doc.tax_region_id) : {},
    created_at: doc.created_at,
    updated_at: doc.updated_at,
    deleted_at: null,
    created_by: actor,
    is_combinable: false,
  }
}

// Divergences E and F: the six members Market takes, with a minted id and a folded code.
function marketRate(body, id) {
  const sent = {...body, id}
  for (const key of Object.keys(sent)) {
    if (!["id", "name", "code", "country", "rate", "tax_region_id"].includes(key)) delete sent[key]
  }
  if ("code" in sent) {
    casing.set(id, sent.code)
    sent.code = String(sent.code).toLowerCase()
  }
  if ("rate" in sent) sent.rate = bps(sent.rate)
  return sent
}

// Divergence F: one rule per call, and the answer carries the rate's whole rule list.
async function fileRules(id, rules, config) {
  const kept = []
  for (const rule of rules ?? []) {
    const {data} = await api.post(`${rates}/${id}/rules`, {
      reference: rule.reference, reference_id: rule.reference_id,
    }, config)
    kept.push(...(data.tax_rate?.rules ?? []))
  }
  filed.set(id, kept)
}

async function createRate(body, config) {
  const id = minted()
  const {status, data} = await api.post(rates, marketRate(body, id), config)
  const row = data.taxrate
  assert.ok(row?.id, "Market must file the rate under the id the adapter minted")
  made.rates.push(row.id)
  await fileRules(row.id, body.rules, config)
  return {status, data: {tax_rate: await rateBody(row)}}
}

async function updateRate(id, body, config) {
  const {status, data} = await api.post(`${rates}/${id}`, marketRate(body, id), config)
  const row = data.taxrate
  if (!row?.id) return {status, data}
  return {status, data: {tax_rate: await rateBody(row)}}
}

// Divergences B and D: a complete default_tax_rate becomes the second write Medusa's own workflow
// performs; a body that does not even name a code goes through untouched so Market's refusal stands.
async function createRegion(body, config) {
  const {default_tax_rate, ...region} = body
  if (default_tax_rate && default_tax_rate.code === undefined) return api.post(regions, body, config)
  const response = await api.post(regions, region, config)
  const doc = response.data?.tax_region
  if (!doc?.id) return response
  made.regions.push(doc.id)
  regionDocs.set(doc.id, doc)
  if (default_tax_rate) await createRate({...default_tax_rate, tax_region_id: doc.id}, config)
  return {...response, data: {tax_region: await regionBody(doc)}}
}

const taxApi = {
  get: (path, config) => api.get(path, config),
  post: async (path, body, config) => {
    if (path === regions) return createRegion(body ?? {}, config)
    if (path === rates) return createRate(body ?? {}, config)
    const id = target(path)
    if (id) return updateRate(id, body ?? {}, config)
    return api.post(path, body, config)
  },
  delete: async (path, config) => {
    const id = target(path)
    if (!id) return api.delete(path, config)
    const response = await api.delete(path, config)
    const row = response.data?.taxrate
    if (!row?.id) return response
    return {...response,
      data: {id: row.id, object: "tax_rate", deleted: row.deleted === true}}
  },
}

// Divergence H: Market leaves no soft-deleted rate behind, so a withDeleted read answers empty
// rather than imitating the row the body expects.
const service = {
  async listTaxRates(filter, options = {}) {
    if (options.withDeleted) return []
    return listed(`id=${filter.id}&limit=1`)
  },
}

async function sweep() {
  const {data} = await api.get(`${regions}?country_code=us&limit=300`, adminHeaders)
  const held = (data.tax_regions ?? []).filter((row) => row.currency === null && row.country_code === "us")
  // Country rows first: the parent key and the rate key cascade, so their subtree goes with them.
  const ordered = [...held.filter((row) => row.parent_id === null),
    ...held.filter((row) => row.parent_id !== null)]
  for (const row of ordered) {
    const {status} = await api.delete(`${regions}/${row.id}`, settled)
    assert.notEqual(status, 403, `Admin cannot clear tax region ${row.id} for its tenant`)
    assert.notEqual(status, 400, `Market refused to clear its own tax region ${row.id}`)
  }
}

describe("native Admin tax rate writes", () => {
  before(async () => {
    await sweep()
    const probe = await api.post(regions, {country_code: "us", provider_id: installed}, adminHeaders)
    assert.ok(probe.data.tax_region?.id, "Market must file the region the author probe reads back")
    const probeId = probe.data.tax_region.id
    const {data} = await api.get(`${regions}?id=${probeId}&created_by=${actor}`, adminHeaders)
    await api.delete(`${regions}/${probeId}`, settled)
    assert.deepEqual(data.tax_regions.map((row) => row.id), [probeId],
      `Market must file region author ${actor}, which regionBody() reports for divergence C`)
  })

  afterEach(async () => {
    while (made.rates.length) await api.delete(`${rates}/${made.rates.pop()}`, settled)
    while (made.regions.length) await api.delete(`${regions}/${made.regions.pop()}`, settled)
    filed.clear()
    casing.clear()
    regionDocs.clear()
  })

  after(sweep)

  cases({api: taxApi, adminHeaders, service})

  // The evidence behind divergence B, kept out of the pinned text: the first body's 400 is real,
  // and the refusal Market quotes is its own rule rather than the missing code.
  it("refuses a region default rate with Market's own reason", async () => {
    const refusal = await api.post(regions, {
      country_code: "us",
      default_tax_rate: {rate: 2, name: "default rate"},
    }, adminHeaders).then(() => null, (error) => error.response)
    assert.ok(refusal, "Market must refuse a region create that names default_tax_rate")
    assert.equal(refusal.status, 400)
    assert.ok(typeof refusal.data?.message === "string" && refusal.data.message.length > 0)
    assert.notEqual(refusal.data.message,
      "Invalid request: Field 'default_tax_rate, code' is required",
      "divergence B: Market refuses the member itself, not the code inside it")
  })

  // The evidence behind divergences E and G: the stored code is the folded one, the rate document
  // carries nine members and no metadata, is_combinable, rules or deleted_at, and a write that names
  // a member Market has no column path for is refused rather than quietly dropped.
  it("files a rate on the six members Market writes", async () => {
    const region = await api.post(regions, {country_code: "us", provider_id: installed}, adminHeaders)
    const country = region.data.tax_region
    made.regions.push(country.id)
    const id = minted()
    const {data} = await api.post(rates, {
      id, name: "Market grammar", code: "RATE2", tax_region_id: country.id, rate: 1200,
    }, adminHeaders)
    made.rates.push(data.taxrate.id)
    assert.equal(data.taxrate.code, "rate2", "divergence E: the code grammar is lowercase-only")
    assert.equal(data.taxrate.rate, 1200, "divergence E: the rate is hundredths of a percent")
    assert.deepEqual(Object.keys(data.taxrate).sort(), [
      "code", "country", "created_at", "id", "name", "province_code", "rate", "tax_region_id",
      "updated_at"], "divergence G: Market reports no metadata, is_combinable or rules")
    const refusal = await api.post(`${rates}/${id}`, {
      id, code: "rate2", rate: 1200, is_combinable: true, metadata: {you: "know it"},
    }, adminHeaders).then(() => null, (error) => error.response)
    assert.equal(refusal?.status, 400, "divergence G: neither member is a writable rate field")
  })

  // The evidence behind divergence H: the deleted rate leaves the registry, so withDeleted has no row
  // to report and the delete envelope is re-keyed off Market's own {taxrate:...} answer.
  it("removes a deleted rate from the registry outright", async () => {
    const region = await api.post(regions, {country_code: "us", provider_id: installed}, adminHeaders)
    made.regions.push(region.data.tax_region.id)
    const id = minted()
    const written = await api.post(rates, {
      id, name: "Removed rate", code: "removed", tax_region_id: region.data.tax_region.id, rate: 1000,
    }, adminHeaders)
    assert.deepEqual(written.data.taxrate.id, id)
    const asked = {...adminHeaders, validateStatus: () => true}
    const dropped = await api.delete(`${rates}/${id}`, asked)
    assert.equal(dropped.status, 200)
    assert.deepEqual(dropped.data, {taxrate: {id, deleted: true}},
      "Market answers the rate delete inside its own envelope, without an object member")
    assert.equal((await api.get(`${rates}/${id}`, asked)).status, 404,
      "a removed rate must stop answering reads")
    assert.deepEqual(await listed(`id=${id}&limit=1`), [],
      "divergence H: Market leaves no soft-deleted rate for withDeleted to report")
  })

  // The evidence behind divergences A and D on the read side: one region document answers both names,
  // and the four members the bodies complete are absent from it.
  it("answers one region document under both names", async () => {
    const region = await api.post(regions, {country_code: "us", provider_id: installed}, adminHeaders)
    made.regions.push(region.data.tax_region.id)
    const {data} = await api.get(`${regions}/${region.data.tax_region.id}`, adminHeaders)
    assert.deepEqual(data.zone, data.tax_region, "region and destination views must agree")
    assert.equal(data.tax_region.currency, null, "a tax region is not a priced destination")
    for (const member of ["created_by", "deleted_at", "parent", "tax_rates"]) {
      assert.equal(member in data.tax_region, false, `${member} is supplied, never reported`)
    }
  })
})
