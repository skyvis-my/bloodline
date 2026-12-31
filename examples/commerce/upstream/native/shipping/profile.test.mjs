// Market-only contract suite for the Admin shipping-profile slice. The pinned body is a
// byte-exact copy of the Medusa v2.25.6 Admin spec (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9),
// recorded in profile.ranges.json and verified against the git objects by source-check.mjs here.
//
// Upstream builds its server with medusaIntegrationTestRunner and snapshots the database in
// beforeAll; here directories() picks the native Blood entry (name "market", the Axios client at
// MARKET_BASE with the demo admin bearer) and the profile registry is swept over Admin HTTP
// instead. The Medusa pair in directories()[1] is deliberately unused: the parity suite at
// ../../parity/shipping-profile/run.test.mjs already drives the same body through both servers.
import {after, before, describe} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./profile-cases.mjs"

const profiles = "/admin/shipping-profiles"
// A profile the previous sweep already retired is a clean sweep, not a failure.
const settled = (config) => ({...config, validateStatus: (status) => status === 200 || status === 404})

const live = Boolean(process.env.FIXTURE && process.env.MARKET_BASE)
describe("native Admin shipping profiles", {
  skip: live ? false
    : "requires the running native server: set FIXTURE and MARKET_BASE, then run sh examples/commerce/run.sh native contracts shipping",
}, async () => {
  const [{name, api, adminHeaders}] = directories()
  assert.equal(name, "market", "Native slices pin the market entry only")

  // The pinned body asserts exactly one row after its own create, so the tenant's live profile
  // registry has to be empty when it starts. Nothing in the demo seed writes a profile row, which
  // leaves only leftovers from an aborted run (and any other suite that posts profiles to this
  // tenant at the same time) to clear. Deletion is soft and options keep their shipping_profile_id
  // (admin/shipping/options.blood:79-84), so retiring a profile never strands a seeded option.
  async function sweep() {
    const {data} = await api.get(`${profiles}?limit=100`, adminHeaders)
    for (const row of data.shipping_profiles ?? []) {
      const {status} = await api.delete(`${profiles}/${row.id}`, settled(adminHeaders))
      assert.notEqual(status, 403, `Admin cannot retire its own shipping profile ${row.id}`)
    }
  }

  before(async () => { await sweep() })
  after(async () => { await sweep() })

  cases({api, adminHeaders})
})
