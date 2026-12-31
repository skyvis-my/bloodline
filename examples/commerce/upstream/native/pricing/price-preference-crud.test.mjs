// Market-only contract suite for the Admin price-preference CRUD slice: create, create with the
// default tax inclusivity, list, filter by attribute, get by id, update, update tax inclusivity and
// delete. The eight bodies under test are byte-exact copies of Medusa v2.25.6 integration tests
// (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9), pinned in price-preference-crud.ranges.json and
// verified against the git objects by source-check.mjs in this folder.
//
// OVERLAP: every one of these eight ranges is already pinned in this checkout -- lines 48-68,
// 132-147 and 172-190 by ../../parity/price-preference/ranges.json and lines 70-89, 93-112, 113-128,
// 151-171 and 194-226 by ../../parity/price-preference-crud/ranges.json. Both parity suites replay
// them against this same server, and parity/price-preference/run.test.mjs:10-45 additionally carries
// five native-only checks (409 on a duplicate attribute+value, 400 on an unknown member, 404 on a
// missing update target, exact id sets after delete, and the storefront denial) that this slice
// deliberately does not repeat. What this pair adds is the area as one native file -- all eight
// bodies on one host, and a prior-state restore in after so the group leaves the shared preference
// registry as it found it, which neither parity runner does.
//
// Upstream drives these bodies from `medusaIntegrationTestRunner`: beforeAll creates the two
// preferences and `dbUtils.snapshot()` (spec 15-44) hands every body a restored database. Market has
// one persistent Postgres for the whole process, so the snapshot is replayed by hand -- before and
// after each body, sweep() clears the Medusa-shaped rows and seed() rebuilds the three rows the
// bodies assert on, exactly the way ../../parity/price-preference-crud/run.test.mjs does. The
// pinned texts hard-code `region-1`, `region-2`, `EUR` and `eur`, so unlike the tax slices this
// slice cannot namespace its own rows; per-body isolation comes from the restore, and the file must
// run serially, which is what --test-concurrency=1 in examples/commerce/run.sh gives this group.
// directories()[1] (the Medusa reference pair) is not used at all here.
//
// Native behavior this replay depends on, all of it already Medusa-shaped -- no envelope or value
// adapter is needed for this area, unlike ./tax-rate-read-cases.mjs:
//   1. Documents. POST/GET answer {price_preference} and the list answers
//      {price_preferences, count, limit, offset} with attribute/value/is_tax_inclusive plus the
//      timestamps (native/admin/pricing/rates.sql:196-244), which is what the bodies read through
//      `.data.price_preference(s)`. The list is filtered by attribute, value or id and refuses any
//      other member, a non-(currency_code|region_id) attribute, an empty value or a page outside
//      1..300 with 400 (rates.sql:213-227).
//   2. Ids. Market mints `pref_<32 hex>` on create (rates.sql:304) and the bodies only pass the id
//      they were handed back into the path, so nothing here pins an id format. Because the id is
//      minted, seed() cannot restore a swept row's id; that is safe, since the quote looks a
//      preference up by (attribute, value) and never by id (native/sql/20_cart.sql:80-83,
//      native/admin/pricing/tax.sql:106-113).
//   3. Default tax inclusivity. A create without is_tax_inclusive stores false
//      (rates.sql:327, is_tax_inclusive boolean DEFAULT false in prototype/medusa/schema.sql:1187),
//      which is the whole of the second pinned body.
//   4. Uniqueness. (attribute, value) is unique while deleted_at IS NULL
//      (prototype/medusa/schema.sql:2541) and a clashing create answers 409 (rates.sql:329), so the
//      trio below must stay pairwise distinct and sweep() has to run before every body that creates
//      `region-2`.
//   5. Deletes are real removals and answer {id, object, deleted} (rates.sql:352-360), matching the
//      third assertion of the last body; a later read of the same id is 404 (rates.sql:253).
//   6. Currency values are compared case-insensitively at quote time -- lower(pref.value) = currency
//      (native/sql/20_cart.sql:82, tax.sql:110) -- while the API keeps the raw string
//      (rates.sql:299) and the unique index compares it exactly. `EUR` and `eur` therefore coexist
//      as two rows for the delete body even though both fold onto the same currency in a quote.
//   7. Legacy rows. The same routes also accept the old price-list body and file it under the
//      internal `bloodline_legacy` attribute (rates.sql:276-290). Those rows are invisible to an
//      attribute filter and irrelevant to arrayContaining, so sweep() leaves them alone instead of
//      deleting state this slice does not own.
import {after, before, beforeEach, describe} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./price-preference-crud-cases.mjs"

const [{api, adminHeaders}] = directories()
const preferences = "/admin/price-preferences"
// A sweep that already removed the row is a clean sweep, not a failure.
const tolerant = {...adminHeaders, validateStatus: status => status === 200 || status === 404}

// Medusa's snapshot state: the two rows its beforeAll posts (spec 19-41) plus the lowercase
// currency preference its store seed carries, which the last body asserts on.
const snapshot = [
  {attribute: "currency_code", value: "eur", is_tax_inclusive: false},
  {attribute: "region_id", value: "region-1", is_tax_inclusive: true},
  {attribute: "currency_code", value: "EUR", is_tax_inclusive: true},
]

describe("native Admin price preference CRUD", () => {
  // The holder the bodies close over, re-filled before every body the way upstream's
  // snapshot() re-fills pricePreference1.
  const pricePreference1 = {}
  let prior

  async function listed(attribute) {
    const {data} = await api.get(`${preferences}?attribute=${attribute}&limit=300`, adminHeaders)
    // count is the filtered total, so anything short of the page would hide rows the bodies see.
    assert.equal(data.price_preferences.length, data.count,
      `Preference page for ${attribute} must cover the whole result`)
    return data.price_preferences
  }

  async function sweep() {
    for (const attribute of ["currency_code", "region_id"]) {
      for (const row of await listed(attribute)) {
        await api.delete(`${preferences}/${row.id}`, tolerant)
      }
    }
  }

  async function seed() {
    for (const body of snapshot) {
      const {data} = await api.post(preferences, body, adminHeaders)
      assert.equal(data.price_preference?.value, body.value,
        "Market must echo the pinned attribute and value it filed")
      assert.equal(data.price_preference.attribute, body.attribute)
      if (body.value === "region-1") Object.assign(pricePreference1, data.price_preference)
    }
  }

  async function reset() {
    for (const key of Object.keys(pricePreference1)) delete pricePreference1[key]
    await sweep()
    await seed()
  }

  before(async () => {
    prior = (await listed("currency_code")).concat(await listed("region_id"))
    await reset()
  })

  // The registry is shared with every other suite in this group and with the seeded store, so
  // hand back what this file found -- as (attribute, value, is_tax_inclusive) rows, since Market
  // mints the id on create.
  after(async () => {
    await sweep()
    for (const row of prior) {
      await api.post(preferences, {
        attribute: row.attribute, value: row.value, is_tax_inclusive: row.is_tax_inclusive,
      }, tolerant)
    }
  })

  beforeEach(reset)

  cases({api, adminHeaders, pricePreference1})
})
