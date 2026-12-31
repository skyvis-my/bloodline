// Market-only contract suite for the Admin tax-region update slice. The two bodies under
// test are byte-exact copies of Medusa v2.25.6 integration tests (commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9), pinned in tax-region-update.ranges.json and
// verified against the git objects by source-check.mjs in this folder.
//
// Upstream drives these bodies from a Jest container, a dbUtils snapshot and a beforeEach
// that writes the region rows directly; here the seed is replayed over Admin HTTP against
// directories()[0] (MARKET_BASE with the demo admin bearer). The Medusa reference pair in
// directories()[1] is deliberately not used -- the parity suite at
// ../../parity/tax-region/run.test.mjs already runs both servers side by side.
import {after, afterEach, before, beforeEach, describe, it} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./tax-region-update-cases.mjs"

const [{api, adminHeaders}] = directories()
const regions = "/admin/tax-regions"
// A delete of a row a previous sweep already removed is a clean sweep, not a failure.
const gone = config => ({...config, validateStatus: status => status === 200 || status === 404})

describe("native Admin tax region updates", () => {
  // The holder the bodies close over. Upstream rebuilds `taxRegion` in its beforeEach
  // (spec 32-54), so each body starts on a fresh us/tx province under a us country region.
  const taxRegion = {}
  let seeded

  // Market keys a tax region by (tenant, country, province_code), not by its generated id
  // (admin/migrations/99/99_tax_regions.sql:26-28), and the pinned bodies name `us`, `tx`,
  // `ny` and `ca` literally, so this slice cannot namespace its own rows the way a suite
  // with random names does. Clearing the `us` region registry before and after is the only
  // way a replayed body starts on the country it asserts on. Priced destinations share the
  // table with regions (zones.blood:10-11), so only rows carrying no currency are dropped --
  // that keeps the seeded `home` destination, which native/checks/commerce_evidence.sql reads
  // back, and another tenant's rows are already outside this token's list.
  async function sweep() {
    const {data} = await api.get(`${regions}?country_code=us&limit=100`, adminHeaders)
    const rows = (data.tax_regions ?? []).filter(row => row.currency === null)
    const nested = rows.filter(row => row.parent_id !== null)
    // Country rows first: the parent key is ON DELETE CASCADE, so their provinces go with them.
    for (const row of rows.filter(row => row.parent_id === null).concat(nested)) {
      await api.delete(`${regions}/${row.id}`, gone(adminHeaders))
    }
  }

  before(async () => { await sweep() })
  after(async () => { await sweep() })

  beforeEach(async () => {
    // Same two POSTs as upstream's beforeEach, in the same order and with the same bodies.
    const parent = (await api.post(regions, {
      country_code: "us",
      provider_id: "tp_system",
    }, adminHeaders)).data.tax_region
    assert.equal(parent.province_code, null, "Country region seed must not carry a province")
    seeded = parent.id
    const province = (await api.post(regions, {
      country_code: "us",
      province_code: "tx",
      parent_id: parent.id,
      metadata: { test: "created" },
    }, adminHeaders)).data.tax_region
    assert.equal(province.country_code, "us", "Market must echo country_code, which the bodies read")
    assert.equal(province.provider_id, null, "A seed without a provider must read back provider_id null")
    assert.deepEqual(province.metadata, { test: "created" }, "Market must store metadata verbatim")
    Object.assign(taxRegion, province)
  })

  afterEach(async () => {
    const id = seeded
    seeded = undefined
    for (const key of Object.keys(taxRegion)) delete taxRegion[key]
    if (id) await api.delete(`${regions}/${id}`, gone(adminHeaders))
  })

  cases({api, adminHeaders, taxRegion})

  // Divergence check, outside the pinned text: everything the bodies assert on the response
  // document holds on Market only because of aliases and a shared table. Market answers every
  // tax-region read with one document under both `zone` and `tax_region`
  // (admin/regions/zones.blood:33) and names the stored country column twice, as `country` and
  // `country_code` (zones.blood:14-19). Upstream sends `re_region_*` ids; Market mints
  // `txreg_<32 hex>` (zones.blood:8), which the bodies only require to be a string. Writes
  // answer 200 rather than 201, and an update takes only `province_code`, `provider_id` and
  // `metadata`, keeping absent members at their stored value (admin/tax/taxwrite.blood:93-102)
  // -- the partial-update behaviour the first pinned body is built to show.
  it("serves the pinned field names off the Market region document", async () => {
    const {data} = await api.get(`${regions}/${taxRegion.id}`, adminHeaders)
    assert.deepEqual(data.zone, data.tax_region, "Region and destination views must agree")
    assert.equal(data.tax_region.country, "us")
    assert.equal(data.tax_region.country_code, data.tax_region.country, "country_code is an alias")
    assert.equal(data.tax_region.currency, null, "A tax region is not a priced destination")
    assert.equal(data.tax_region.parent_id, seeded)
    assert.match(data.tax_region.id, /^txreg_/)
    assert.deepEqual(data.tax_region.children, [])
  })

  // The second pinned body hangs a province under another province. Market accepts that
  // because its parent rule only asks for a region row of the same country that carries no
  // currency (zones.blood:197-199), and a single delete of the country row then removes the
  // whole subtree through the cascade (99_tax_regions.sql:23-24), which is what afterEach uses
  // to clean up after that body adds its grandchild.
  it("hangs a province under a province and clears it with the country", async () => {
    const {data} = await api.post(regions, {
      country_code: "us",
      parent_id: taxRegion.id,
      province_code: "ny",
    }, adminHeaders)
    assert.equal(data.tax_region.provider_id, null)
    assert.equal(data.tax_region.parent_id, taxRegion.id)
    const {data: parent} = await api.get(`${regions}/${taxRegion.id}`, adminHeaders)
    assert.deepEqual((parent.tax_region.children ?? []).map(row => row.province_code), ["ny"])
  })
})
