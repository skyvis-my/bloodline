// Market-only contract suite for the Admin tax-region lifecycle slice. The six bodies run from
// tax-region-lifecycle-cases.mjs, byte-exact copies of Medusa v2.25.6 (commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9) integration tests pinned in
// tax-region-lifecycle.ranges.json and re-read from the git objects by source-check.mjs here.
//
// Directories()[0] only: the Axios client at MARKET_BASE with the demo admin bearer. The Medusa
// reference pair is not used; ../../parity/tax-region already runs both servers side by side.
//
// Replacing the per-test database snapshot. Upstream restores the database before each body
// (tax.spec.ts:28) and writes its fixtures in process through appContainer.resolve(Modules.TAX)
// (tax.spec.ts:21-22), then leaves the rows behind. A region is keyed by (tenant, country,
// province_code) with no name to namespace (admin/migrations/99/99_tax_regions.sql:26-28) and the
// pinned bodies spell `us`, `uk`, `tx`, `ny` and `florida` literally, so per-case isolation comes
// from clearing the `us` registry instead: before(sweep) and beforeEach(sweep) drop every
// currency-less `us` row, country rows first because the parent key cascades
// (99_tax_regions.sql:23-24), and after(sweep) leaves the registry as it was found. Rows with a
// currency are priced destinations sharing this table (admin/regions/zones.blood:9-11), so the
// seeded `home` destination stays put. Every rate row an adapter mints carries a fresh
// `txrate_<uuid>` id and disappears with the region it hangs under.
//
// Market divergences the adapters carry, and the three they cannot:
//   A. Envelope and field list. Every region read answers one document twice, under `zone` and
//      `tax_region`, whose members are id, name, country, currency, rate, created_at, updated_at,
//      country_code, province_code, provider_id, metadata, parent_id, children
//      (admin/regions/zones.blood:12-19,33). The pinned retrieve compares a whole Medusa
//      document, so medusaRegion() keeps the nine shared members, drops the four priced-only ones
//      and the sibling `zone` key, and adds created_by, deleted_at and parent as null, because
//      Market has no author column, no deleted_at column and expands no relations, plus tax_rates
//      read back from GET /admin/tax-rates?tax_region_id=.
//   B. Rate units. A tax-rate write takes an integer count of hundredths of a percent
//      (native/admin/pricing/rates.sql:124), where Medusa sends a percentage, so bps() scales the
//      two rate writes, and a rate row needs a client-side `id` that Medusa mints itself.
//   C. Region writes. A country row must name the installed provider
//      (admin/regions/zones.blood:53-59), a province row must hang under a same-country region and
//      may not carry a provider (99_tax_regions.sql:17-20), and an unknown member is refused, so
//      the create in the last body goes through as the two writes Medusa's workflow performs.
//   D. provider_id. Market cannot hold a country region without a provider, while the pinned
//      retrieve asserts provider_id null. The fixture creates the only kind of country row Market
//      accepts and reports what comes back, so that body stays red on this one member.
//   E. deleted_at. A region delete is outright: admin/db.blood:205 issues a DELETE, the row 404s
//      afterwards and nothing carries a deleted_at, so the withDeleted read in the last body
//      answers an empty list and its two closing assertions stay red. The delete envelope itself,
//      {id, object: "tax_region", deleted: true}, matches (admin/tax/taxrules.blood:115).
//   F. tax-region.spec.ts:169-181 is unpinned. updateTaxRegionsWorkflow reaches the TAX module
//      through the test container and asserts on a Jest spy, so there is no Admin request to
//      replay; the case is dropped from this slice rather than imitated with a fake container.
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {after, before, beforeEach, describe, it} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./tax-region-lifecycle-cases.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()
const regions = "/admin/tax-regions"
const rateRoute = "/admin/tax-rates"
const installed = "tp_system"
const minted = (kind) => kind + "_" + randomUUID().replaceAll("-", "")
const bps = (percent) => Math.round(percent * 100)
// A row the previous sweep already removed is a clean sweep, not a failure.
const settled = {...adminHeaders, validateStatus: (status) => status === 200 || status === 404}

describe("native Admin tax region lifecycle", () => {
  const listed = async (query) =>
    ((await api.get(`${regions}?${query}`, adminHeaders)).data.tax_regions) ?? []
  const kept = (rows, country) => rows.filter((row) =>
    row.country_code === country && row.currency === null && row.province_code === null)

  async function sweep() {
    const held = (await listed("country_code=us&limit=300"))
      .filter((row) => row.currency === null && row.country_code === "us")
    // Country rows first: the parent key is ON DELETE CASCADE, so their provinces go with them.
    const parents = held.filter((row) => row.province_code === null)
    for (const row of [...parents, ...held.filter((row) => row.province_code !== null)]) {
      const {status} = await api.delete(`${regions}/${row.id}`, settled)
      assert.notEqual(status, 403, `Admin cannot clear tax region ${row.id} for its tenant`)
      assert.notEqual(status, 400, `Market refused to clear its own tax region ${row.id}`)
    }
  }

  // Several provinces stack under one country row inside a case, so the country is written once.
  async function openCountry(country_code) {
    const [held] = kept(await listed(`country_code=${country_code}&limit=300`), country_code)
    if (held) return held
    const {data} = await api.post(regions, {country_code, provider_id: installed}, adminHeaders)
    assert.ok(data.tax_region?.id, "Market must file the country region the bodies hang rows on")
    return data.tax_region
  }

  async function openProvince(country_code, province_code) {
    const parent = await openCountry(country_code)
    const {data} = await api.post(regions,
      {country_code, province_code, parent_id: parent.id}, adminHeaders)
    assert.ok(data.tax_region?.id, `Market must file the ${province_code} province`)
    return data.tax_region
  }

  // Divergence A: the nine members both documents name, plus the three Market has no column for
  // and the rate list read back from the route that actually holds them.
  async function medusaRegion(doc) {
    assert.ok(doc?.id, "Market must answer a region document")
    const {data} = await api.get(`${rateRoute}?tax_region_id=${doc.id}`, adminHeaders)
    return {
      id: doc.id,
      country_code: doc.country_code,
      province_code: doc.province_code,
      parent_id: doc.parent_id,
      provider_id: doc.provider_id,
      created_by: null,
      created_at: doc.created_at,
      updated_at: doc.updated_at,
      tax_rates: data.tax_rates ?? data.taxrates ?? [],
      deleted_at: null,
      metadata: doc.metadata,
      children: doc.children,
      parent: null,
    }
  }

  // The tax module the module spec seeds through, answered over the routes listed in ours.txt.
  const service = {
    async createTaxRegions(input) {
      const wanted = Array.isArray(input) ? input : [input]
      const made = []
      for (const row of wanted) {
        made.push(row.province_code
          ? await openProvince(row.country_code, row.province_code)
          : await openCountry(row.country_code))
      }
      return Array.isArray(input) ? made : made[0]
    },
    async createTaxRates(body) {
      const {data} = await api.post(rateRoute, {
        id: minted("txrate"), name: body.name, code: body.code,
        tax_region_id: body.tax_region_id, rate: bps(body.rate),
      }, adminHeaders)
      const row = data.taxrate ?? data.tax_rate
      assert.ok(row?.id, "Market must file the rate the body reads back")
      return row
    },
    // Divergence E: a removed region leaves no row to report a deleted_at from, so this answers
    // what the registry really holds rather than the row the pinned body expects.
    async listTaxRegions(filter, options = {}) {
      if (options.withDeleted) return []
      return (await listed(`id=${filter.id}&limit=1`)).filter((row) => row.id === filter.id)
    },
  }

  const taxApi = {
    get: async (path, config) => {
      const response = await api.get(path, config)
      if (!new RegExp("^" + regions + "/[^/?]+$").test(path)) return response
      return {...response, data: {tax_region: await medusaRegion(response.data.tax_region)}}
    },
    post: async (path, body, config) => {
      // Divergence C: default_tax_rate is an unknown member of a Market region create, so this
      // makes the second write Medusa's own workflow makes.
      if (path === regions && body?.default_tax_rate) {
        const {default_tax_rate, ...region} = body
        const created = await api.post(path, region, config)
        await api.post(rateRoute, {
          id: minted("txrate"), name: default_tax_rate.name, code: default_tax_rate.code,
          tax_region_id: created.data.tax_region.id, rate: bps(default_tax_rate.rate),
        }, config)
        return created
      }
      return api.post(path, body, config)
    },
    delete: (path, config) => api.delete(path, config),
  }

  before(sweep)
  beforeEach(sweep)
  after(sweep)

  cases({api: taxApi, adminHeaders, service})

  it("answers one region document under both names", async () => {
    const region = await openCountry("us")
    const {data} = await api.get(`${regions}/${region.id}`, adminHeaders)
    assert.deepEqual(data.zone, data.tax_region, "region and destination views must agree")
    assert.equal(data.tax_region.currency, null, "a tax region is not a priced destination")
    assert.equal(data.tax_region.provider_id, installed, "divergence D: a country row names a provider")
    assert.deepEqual(data.tax_region.children, [])
    assert.equal(data.tax_region.parent_id, null)
    await api.delete(`${regions}/${region.id}`, settled)
  })

  // The evidence behind divergence E, kept out of the pinned text.
  it("removes a deleted region from the registry outright", async () => {
    const province = await openProvince("us", "ca")
    const asked = {...adminHeaders, validateStatus: () => true}
    assert.equal((await api.delete(`${regions}/${province.id}`, asked)).status, 200)
    assert.equal((await api.get(`${regions}/${province.id}`, asked)).status, 404,
      "a removed region must stop answering reads")
    assert.deepEqual((await listed("country_code=us&province_code=ca&limit=10"))
      .filter((row) => row.country_code === "us"), [],
      "divergence E: Market leaves no soft-deleted row behind")
  })
})
