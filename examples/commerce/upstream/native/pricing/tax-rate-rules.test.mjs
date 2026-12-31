// Market-only contract suite for the Admin tax-rule slice. Both pinned bodies are byte-exact copies
// of Medusa v2.25.6 (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9) integration-tests/modules/
// __tests__/tax/admin/tax.spec.ts lines 109-251 and 535-672, held in tax-rate-rules-cases.mts and
// proven against the git objects by source-check.mjs in this folder.
//
// Why the pinned text is a .mts twin: tax.spec.ts:621 asserts through a TypeScript non-null assertion,
//   const toDeleteId = rules.find((r) => r.reference_id === "prod_1111")!.id
// and Node will not parse that "!" in a .mjs. Type stripping is keyed on the .mts extension, so this
// runner needs no flag. The native group is launched as `node --test --test-concurrency=1
// native/<group>/*.test.mjs` (examples/commerce/run.sh:286,290) and already ships that shape:
// native/account/transfer-accept.test.mjs:24 imports ./transfer-accept-cases.mts, whose `(e: any)` at
// line 52 is just as unparseable as .mjs, and native/catalog-admin/product-import-options-cases.mts:14
// states the same rule for its `(p: any)` annotations. check.mjs:82 records the cases.mjs / cases.mts
// twin convention; upstream/run.sh:74 is the lone place that still passes the flag explicitly.
//
// Upstream drives those bodies from a Jest container with a dbUtils snapshot (spec 28) and a second
// seeded provider; neither exists here. Each block files its own region and rates through Admin HTTP
// against directories()[0] (MARKET_BASE with the `Bearer admin` subject) and afterEach removes them,
// because Market keeps at most one registry row per country without a province
// (prototype/medusa/schema.sql:2706) and a leftover `us` region would answer the next create with 409.
// The Medusa reference pair in directories()[1] is deliberately unused.
//
// Native divergences, each carried by an adapter instead of the pinned text:
//   1. Envelope. A rate write or read answers {taxrate:...} (rates.sql:100,166), never {tax_rate:...},
//      and the collection answers with both `taxrates` and the Medusa `tax_rates` alias
//      (rates.sql:84-85). Every adapter below reports the status Market actually sent.
//   2. Rate units. A write takes an integer in hundredths of a percent, 0..10000 (rates.sql:124),
//      applied as bps when tax is assessed (tax.sql:130), while Medusa reports a percentage. The
//      adapters scale x100 in and /100 out.
//   3. Identifiers and codes. POST /admin/tax-rates requires a client-supplied `id` and takes exactly
//      id/name/code/country/rate/tax_region_id (rates.sql:113); Medusa mints the id and takes rules,
//      is_default, is_combinable and metadata in the same body. The adapter mints a unique lowercase
//      id, files only the accepted members and remembers what the body asked for. A stored code is
//      restricted to ^[a-z0-9_-]{1,64}$ (rates.sql:118), so the bodies' "RATE2" and "DEFAULT" are
//      lowercased going in and reported back as filed.
//   4. Inline rules. That allowlist has no `rules` member, so an inline rule set on a create is
//      replayed as one POST /admin/tax-rates/:id/rules per entry (zones.sql:297), and an update that
//      replaces the set first removes the existing rules through DELETE /admin/tax-rates/:id/rules/:id
//      (zones.sql:336). At-risk: Market reaches the upstream rule counts through the rule routes
//      rather than a nested write on the rate row.
//   5. No rule read. Rules are only projected on the rule-write responses (zones.sql:284-295): the
//      rate document carries no rules member (rates.sql:7-16) and no route lists them.
//      service.listTaxRateRules therefore serves the set recorded from the last rule write, re-keyed
//      onto the Medusa rule shape, which is why the 535-672 replay keeps every write in this process.
//   6. Region writes. POST /admin/tax-regions takes only country_code/province_code/provider_id/
//      parent_id/metadata (zones.sql:183) and refuses a country with neither province nor provider
//      (zones.sql:194), so `default_tax_rate` is filed as a separate rate on the region the route
//      created, flagged as the default for the collection assertion, and the provider is the one
//      installed `tp_system` row (zones.sql:8).
//   7. Document shape. A region read carries id, country_code, province_code, provider_id, metadata,
//      parent_id, children, created_at, updated_at plus the priced-destination members
//      (zones.sql:12-20); a rate document carries id, name, code, country, rate, created_at,
//      updated_at and, for a registry zone, tax_region_id and province_code (rates.sql:7-16). The
//      pinned bodies compare whole documents, so medusaRegion/medusaRate drop the destination members
//      and country/province_code from the rate, and supply what is stored but never surfaced:
//      deleted_at null (rows are removed outright, rates.sql:183-184, zones.sql:268-271), metadata
//      null (the column holds tenant/external_id bookkeeping, rates.sql:157, zones.sql:214),
//      created_by the subject this suite authenticates as (stored as the actor at rates.sql:158 and
//      zones.sql:215, projected nowhere) and is_combinable false. is_default is the adapter's own
//      record of which rate a body filed as default: the column is real (schema.sql:1861) but has no
//      write member and no projection, and Market keeps Medusa's one-default-rate-per-region rule
//      (schema.sql:2683). At-risk, since no Market document can be read back to confirm it.
//   8. tax_region on a rate. The native rate document expands no relations, so a rate response reads
//      the region back over GET /admin/tax-regions/:id; collection rows leave it out, as the pinned
//      collection assertion does not ask for it.
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {after, afterEach, before, describe} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./tax-rate-rules-cases.mts"

const [{api, adminHeaders}] = directories()
const rates = "/admin/tax-rates"
const regions = "/admin/tax-regions"
const BPS = 100
// The subject this suite authenticates as; Market stores it as created_by and never reports it.
const ACTOR = "admin"
const percent = rate => typeof rate === "number" ? rate / BPS : rate
// Removing a row a previous sweep already took is a clean sweep, not a failure.
const tolerant = {...adminHeaders, validateStatus: status => status === 200 || status === 404}
const oneRate = new RegExp(`^${rates}/([a-z0-9][a-z0-9_-]{0,63})$`)
const ruleLane = new RegExp(`^${rates}/([a-z0-9][a-z0-9_-]{0,63})/rules$`)
const oneRule = new RegExp(`^${rates}/([a-z0-9][a-z0-9_-]{0,63})/rules/([A-Za-z0-9_-]{1,64})$`)

const made = {rates: [], regions: []}
const filed = new Map()   // rate id -> the code casing and default flag the body filed
const cached = new Map()  // rate id -> rule documents taken from the last rule write

function medusaRule(row, rate) {
  return {
    id: row.id,
    tax_rate_id: row.tax_rate_id,
    reference: row.reference,
    reference_id: row.reference_id,
    created_by: ACTOR,
    created_at: new Date(rate.created_at),
    updated_at: new Date(rate.updated_at),
    deleted_at: null,
    tax_rate: {id: rate.id},
    metadata: null,
  }
}

function medusaRate(doc, extras) {
  const filing = filed.get(doc.id) ?? {}
  return {
    id: doc.id,
    code: filing.code ?? doc.code,
    rate: percent(doc.rate),
    name: doc.name,
    is_default: filing.is_default ?? false,
    metadata: null,
    tax_region_id: doc.tax_region_id,
    created_at: doc.created_at,
    updated_at: doc.updated_at,
    deleted_at: null,
    created_by: ACTOR,
    is_combinable: false,
    ...extras,
  }
}

function medusaRegion(region, tax_rates) {
  return {
    id: region.id,
    country_code: region.country_code,
    parent_id: region.parent_id,
    province_code: region.province_code,
    created_at: region.created_at,
    updated_at: region.updated_at,
    deleted_at: null,
    created_by: ACTOR,
    provider_id: region.provider_id,
    metadata: region.metadata,
    children: region.children,
    parent: region.parent_id === null ? null : {id: region.parent_id},
    tax_rates,
  }
}

async function nativeRegion(id) {
  const {data} = await api.get(`${regions}/${id}`, adminHeaders)
  const region = data.tax_region
  assert.ok(region?.id, "native tax-region read must return the tax_region envelope")
  return region
}

async function nativeRows(region_id) {
  const {data} = await api.get(rates, {...adminHeaders, params: {tax_region_id: region_id}})
  assert.ok(Array.isArray(data.tax_rates), "native tax-rate collection must return tax_rates")
  return data.tax_rates
}

// Divergences 1, 2, 7 and 8: the region document the bodies compare whole.
async function regionBody(region) {
  return medusaRegion(region, (await nativeRows(region.id)).map(row => medusaRate(row)))
}

async function rateDocument(doc) {
  cached.set(doc.id, (doc.rules ?? cached.get(doc.id) ?? []).map(row => medusaRule(row, doc)))
  const extras = {rules: cached.get(doc.id)}
  if (doc.tax_region_id) extras.tax_region = await regionBody(await nativeRegion(doc.tax_region_id))
  return medusaRate(doc, extras)
}

function remember(id, doc, route) {
  assert.ok(doc?.id === id && Array.isArray(doc.rules),
    `native ${route} must answer the tax_rate document with its rules`)
  cached.set(id, doc.rules.map(row => medusaRule(row, doc)))
  return doc
}

// Divergences 4 and 5: one rule through the rule route, whose response becomes the rule read.
async function addRule(id, rule, config) {
  const response = await api.post(`${rates}/${id}/rules`, rule, config ?? adminHeaders)
  return {status: response.status, doc: remember(id, response.data.tax_rate, "rule create")}
}

async function deleteRule(id, rule_id, config) {
  const response = await api.delete(`${rates}/${id}/rules/${rule_id}`, config ?? adminHeaders)
  return {...response, data: {...response.data, parent: await rateDocument(remember(id,
    response.data.parent, "rule delete"))}}
}

// Divergences 2, 3 and 4: mint the id, file only the accepted members, replay an inline rule set as
// rule-route writes, and keep what the body asked for so the response can report it back.
async function createRate(body, config) {
  const id = "tax-rate-rules-" + randomUUID()
  filed.set(id, {code: body.code, is_default: body.is_default === true})
  const response = await api.post(rates, {
    id,
    name: body.name,
    code: String(body.code).toLowerCase(),
    rate: Math.round(body.rate * BPS),
    tax_region_id: body.tax_region_id,
  }, config ?? adminHeaders)
  assert.equal(response.data.taxrate?.id, id, "native tax-rate create must echo the filed id")
  made.rates.push(id)
  let written = {status: response.status, doc: response.data.taxrate}
  for (const rule of body.rules ?? []) written = await addRule(id, rule, config)
  return written
}

// Divergences 4 and 6: the region route takes no default_tax_rate, so the default rate is filed
// against the region it created.
async function postRegion(body, config) {
  const {default_tax_rate: seed, ...region} = body
  const response = await api.post(regions, region, config ?? adminHeaders)
  const doc = response.data.tax_region
  assert.ok(doc?.id, "native tax-region create must return the tax_region envelope")
  made.regions.push(doc.id)
  if (seed) await createRate({...seed, is_default: true, tax_region_id: doc.id}, config)
  return {...response, data: {tax_region: await regionBody(doc)}}
}

async function updateRate(id, body, config) {
  const {rules = [], ...rest} = body
  assert.deepEqual(rest, {}, "only the rule set is replayed through the rate update")
  const current = (await api.get(`${rates}/${id}`, adminHeaders)).data.taxrate
  assert.equal(current?.id, id, "native tax-rate update reads back the stored rate")
  // Divergence 4: Market updates the rate's own scalars (rates.sql:162-163 takes no rules), so the
  // stored document is resent and the rule set is replaced through the rule routes.
  const response = await api.post(`${rates}/${id}`, {
    id: current.id,
    name: current.name,
    code: current.code,
    rate: current.rate,
    tax_region_id: current.tax_region_id,
  }, config ?? adminHeaders)
  let written = {status: response.status, doc: response.data.taxrate}
  for (const row of cached.get(id) ?? []) await api.delete(`${rates}/${id}/rules/${row.id}`, tolerant)
  cached.set(id, [])
  for (const rule of rules) written = await addRule(id, rule, config)
  return written
}

const routed = {
  async get(url, config) {
    const response = await api.get(url, config)
    if (url.split("?")[0] !== rates) return response
    return {...response,
      data: {...response.data, tax_rates: response.data.tax_rates.map(row => medusaRate(row))}}
  },
  async post(url, body, config) {
    if (url === regions) return postRegion(body, config)
    if (url === rates) {
      const {status, doc} = await createRate(body, config)
      return {status, data: {tax_rate: await rateDocument(doc)}}
    }
    const lane = ruleLane.exec(url)
    if (lane) {
      const {status, doc} = await addRule(lane[1], body, config)
      return {status, data: {tax_rate: await rateDocument(doc)}}
    }
    const one = oneRate.exec(url)
    if (one) {
      const {status, doc} = await updateRate(one[1], body, config)
      return {status, data: {tax_rate: await rateDocument(doc)}}
    }
    assert.fail(`no Market adapter for POST ${url}`)
  },
  async delete(url, config) {
    const one = oneRule.exec(url)
    if (one) return deleteRule(one[1], one[2], config)
    return api.delete(url, config)
  },
}

const service = {
  async listTaxRateRules({tax_rate_id}) {
    return cached.get(tax_rate_id) ?? []
  },
}

async function sweep() {
  // Tax regions and priced destinations share one registry (zones.blood:10-11), so only rows carrying
  // no currency are dropped and the seeded `home` destination stays. A region delete takes its rates
  // and their rules with it through the cascading keys (schema.sql:2742-2745), and a country row
  // removes its provinces the same way (schema.sql:2746-2747).
  const {data} = await api.get(`${regions}?country_code=us&limit=100`, adminHeaders)
  const rows = (data.tax_regions ?? []).filter(row => row.currency === null)
  const nested = rows.filter(row => row.parent_id !== null)
  for (const row of rows.filter(row => row.parent_id === null).concat(nested)) {
    await api.delete(`${regions}/${row.id}`, tolerant)
  }
  made.rates.length = 0
  made.regions.length = 0
  cached.clear()
  filed.clear()
}

describe("native Admin tax rates and rules", () => {
  before(async () => { await sweep() })
  after(async () => { await sweep() })

  afterEach(async () => {
    while (made.rates.length) await api.delete(`${rates}/${made.rates.pop()}`, tolerant)
    while (made.regions.length) await api.delete(`${regions}/${made.regions.pop()}`, tolerant)
    cached.clear()
    filed.clear()
  })

  cases({api: routed, adminHeaders, service})
})
