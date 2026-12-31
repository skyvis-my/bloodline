// Native Admin tax-rate reads: retrieving one rate by id and searching the collection, replayed
// verbatim from tax.spec.ts lines 45-80 and 82-107 through ./tax-rate-read-cases.mjs.
//
// Upstream leans on two things this host does not offer, and the runner replaces both:
//   - `dbUtils.snapshot()` (tax.spec.ts:28) gives every test a restored database. Here each block
//     creates its own region and rates through Admin HTTP and afterEach deletes them, so the next
//     block starts on a clean registry the way a restored snapshot does.
//   - `appContainer.resolve(Modules.TAX)` writes fixtures in process. The `service` adapter below
//     does the same writes over the documented public routes, and nothing resolves a container.
// The seeded second provider that tax.spec.ts:31-43 asserts has no native install route at all
// (only GET /admin/tax-providers exists), so that block is excluded from this slice rather than
// rewritten. Nothing here needs a commerce region or currency: the native tax registry is keyed by
// its own regions and is not linked to either.
//
// Native divergences, each carried by an adapter instead of the pinned text:
//   1. Envelope. GET /admin/tax-rates/:id answers {taxrate:...}, not {tax_rate:...}
//      (native/admin/pricing/rates.sql:100). The collection answers with both `taxrates` and the
//      Medusa `tax_rates` alias (rates.sql:84-85), so the search block needs no key rewrite.
//   2. Rate units. A write takes an integer in hundredths of a percent, 0..10000
//      (rates.sql:124, applied as bps when tax is assessed at native/admin/pricing/tax.sql:130),
//      while Medusa reports a percentage. The adapters scale x100 going in and /100 coming out.
//   3. Identifiers. POST /admin/tax-rates requires a client-supplied `id` and takes exactly
//      id/name/code/country/rate/tax_region_id (rates.sql:113-124); Medusa mints the id. The
//      adapter mints a unique lowercase id and hands it back as the pinned body expects.
//   4. Read shape. The native document carries id, name, code, country, rate, created_at,
//      updated_at plus tax_region_id and province_code for a registry region (rates.sql:9-14). The
//      pinned body also compares metadata, is_default, is_combinable, deleted_at, created_by, rules
//      and tax_region, so the adapter supplies them: metadata null (the stored metadata column
//      holds tenant/external_id bookkeeping, rates.sql:158, never a public document), is_default
//      and is_combinable false (schema.sql:1862-1863 column defaults, unsurfaced), deleted_at null
//      (native rows are removed outright, rates.sql:183-184), created_by null (the actor is stored,
//      rates.sql:158, and not reported), rules [] (rules only appear on the rule write responses,
//      native/admin/pricing/zones.sql:284-295) and tax_region read back from
//      GET /admin/tax-regions/:id because the native read expands no relations.
//   5. Region writes. POST /admin/tax-regions refuses a country with neither a province nor a
//      provider (zones.sql:194), so the adapter names the one installed provider `tp_system`
//      (zones.sql:8). Registry rows are unique per country without a province (schema.sql:2706),
//      which is why the region of each block has to be deleted before the next one runs.
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {afterEach, describe} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./tax-rate-read-cases.mjs"

const [{api, adminHeaders}] = directories()
const rates = "/admin/tax-rates"
const regions = "/admin/tax-regions"
const BPS = 100
const percent = rate => typeof rate === "number" ? rate / BPS : rate
const tolerant = {...adminHeaders, validateStatus: status => status === 200 || status === 404}
const made = {rates: [], regions: []}

function medusaRate(doc, tax_region) {
  return {
    id: doc.id,
    code: doc.code,
    rate: percent(doc.rate),
    name: doc.name,
    metadata: null,
    tax_region_id: doc.tax_region_id,
    is_default: false,
    is_combinable: false,
    created_at: doc.created_at,
    updated_at: doc.updated_at,
    deleted_at: null,
    created_by: null,
    rules: [],
    tax_region: tax_region ?? {},
  }
}

// Divergences 1, 2 and 4: re-key the single read and rescale both read surfaces.
async function get(url, config) {
  const response = await api.get(url, config)
  const path = url.split("?")[0]
  if (path.startsWith(rates + "/")) {
    const doc = response.data.taxrate
    assert.ok(doc?.id, "native tax-rate read must return the taxrate envelope")
    const linked = doc.tax_region_id
      ? (await api.get(`${regions}/${doc.tax_region_id}`, adminHeaders)).data.tax_region
      : null
    return {...response, data: {tax_rate: medusaRate(doc, linked)}}
  }
  if (path === rates) {
    const rows = response.data.tax_rates.map(row => ({...row, rate: percent(row.rate)}))
    return {...response, data: {...response.data, tax_rates: rows}}
  }
  return response
}

const service = {
  async createTaxRegions(body) {
    const {data} = await api.post(regions, {...body, provider_id: "tp_system"}, adminHeaders)
    assert.ok(data.tax_region?.id, "native tax-region create must return the tax_region envelope")
    made.regions.push(data.tax_region.id)
    return data.tax_region
  },
  async createTaxRates({tax_region_id, code, name, rate}) {
    const id = "tax-rate-read-" + randomUUID()
    const {data} = await api.post(rates,
      {id, name, code, tax_region_id, rate: Math.round(rate * BPS)}, adminHeaders)
    const doc = data.taxrate
    assert.equal(doc?.id, id, "native tax-rate create must echo the filed id")
    made.rates.push(id)
    return {...doc, rate: percent(doc.rate)}
  },
}

describe("native Admin tax rate reads", () => {
  afterEach(async () => {
    while (made.rates.length) await api.delete(`${rates}/${made.rates.pop()}`, tolerant)
    while (made.regions.length) await api.delete(`${regions}/${made.regions.pop()}`, tolerant)
  })

  cases({api: {get}, adminHeaders, service})
})
