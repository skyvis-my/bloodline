// Native Admin price-list create plus list/detail/search contracts. The seven bodies under test are
// byte-exact copies of Medusa integration tests at commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9, pinned in ./price-list-create-read.ranges.json and
// checked against the git objects by ./source-check.mjs in this folder. They replay against
// directories()[0] only -- the market server on MARKET_BASE with `Bearer admin` -- and
// directories()[1], the Medusa reference pair, is not used here at all.
//
// OVERLAP: ../../parity/price-list/ranges.json already pins all 17 blocks of
// integration-tests/http/__tests__/price-list/admin/price-list.spec.ts, including the seven here,
// and ../../parity/price-list/run.test.mjs replays them against both directories() entries. This
// slice stays self-contained by lead instruction rather than by deduplication. Over that parity
// runner this file adds three things and changes one:
//   1. ./price-list-create-read-cases.mjs plus ./price-list-create-read.ranges.json put the area in
//      the native/pricing group with its own source-check row, where parity keeps it in parity/.
//   2. searchClient from ../search-client.mjs wraps GET. parity/price-list/run.test.mjs:108 hands
//      the raw axios instance to cases, so its `?q=50%` body sends a bare percent sign; this file
//      percent-encodes it, which is why ../search-client.mjs:7 matches `price-lists?q=` at all -- see
//      its own note at ../search-client.mjs:1-2 about strict HTTP parsing. Same fix that
//      native/inventory-admin/reservation-query.test.mjs:4 already uses for the same reason.
//   3. The seed is the minimum the seven bodies actually read: two price-list documents, no region,
//      no shipping profile, no product, no customer group and no quantity tiers, because none of the
//      pinned rows here touches them.
//   4. The sweep is restored in after, which parity's after(clear) at
//      parity/price-list/run.test.mjs:107 does not do.
//
// Native behavior this replay depends on, all read off native/admin/pricing/lists.sql:
//   1. Envelope. A Medusa-shaped create answers {price_list:...} and a list answers
//      {price_lists,count,limit,offset} (lists.sql:469, 547-549), so no re-keying adapter is needed
//      and the bodies read `.data.price_list(s)` directly. The {pricelist:...} envelope the lead
//      recorded applies only to the legacy catalog body -- a request carrying name, id or currency
//      (lists.sql:367, 469, 484) -- which this slice never posts. lists.blood:7 and lists.blood:28
//      show both shapes side by side.
//   2. Fields. `?fields=prices` is what puts a prices array on the document (lists.sql:197, 206-212),
//      and GET by :id with no fields therefore omits it -- the pinned `not.toHaveProperty("prices")`
//      at spec 204 is native behavior, not an adapter effect.
//   3. Stamps. starts_at, ends_at, created_at and updated_at come back as
//      YYYY-MM-DDTHH:MM:SS.mmmZ (lists.sql:25-28), which is the exact form spec 197-200 compares.
//   4. Search. `q` is split on spaces and each term must appear in title or description, case
//      insensitively (lists.sql:512-517, 542-543), and `count` is the filtered total, not the page
//      length (lists.sql:548). Default limit is 50 (lists.sql:501), so a two-row registry is never
//      paged away from the length assertion at spec 211.
//   5. Status filter. shop.admin_query strips the indexed-bracket spelling and folds repeated values
//      into a JSON array (native/sql/91_admin.sql:3-16), so `status[]=draft` reaches this route as
//      {"status":["draft"]} -- which lists.sql:500, 525 reads, and only active and draft are
//      accepted there. The list also hides catalog rows (lists.sql:538), so the sweep cannot strand
//      a legacy list inside a pinned count.
//   6. Route surface. Only list, get, create (:305-307), the two batch writes (:321-322) and the
//      prices read (:373) are wired here (native/sql/91_admin.sql), matching
//      ~/.cache/bloodline/medusa-099ee0f/ours.txt:144-146, 375-378 and 35; there is no
//      DELETE /admin/price-lists/:id/prices/batch, so nothing here removes a tier through that
//      route. None of the seven kept bodies needs one.
//
// Excluded, with reasons in ./price-list-create-read-cases.mjs: spec 118-179, whose pinned
// `expect.stringContaining("cusgroup_")` cannot hold on this server, and the nine further ranges of
// this spec plus price-list/admin/rbac.spec.ts, which sibling slices own.
//
// Unverified without a server: the count and search rows assume this tenant starts with no other
// Medusa-shaped price list. The demo seed carries one legacy list on tenant `second`
// (native/migration/fixture.sql:15-16), and the sweep below clears everything the list route shows
// for this tenant either way, but only a live `sh examples/commerce/run.sh native contracts pricing`
// run -- which needs a root build this agent must not start -- settles the seven bodies for real.
import assert from "node:assert/strict"
import {after, before, beforeEach, describe} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"
import {searchClient} from "../search-client.mjs"
import {cases} from "./price-list-create-read-cases.mjs"

const [{api, adminHeaders}] = directories()
const lists = "/admin/price-lists"
// A sweep that already removed the row is a clean sweep, not a failure.
const tolerant = {...adminHeaders, validateStatus: status => status === 200 || status === 404}
// integration-tests/helpers/fixtures.ts getPricelistFixture at the pinned commit (helpers/fixtures.ts:43-58).
const getPricelistFixture = overrides => ({
  title: "Winter sales",
  description: "Winter sale. 25% off selected items.",
  type: "sale",
  status: "active",
  starts_at: "2022-07-01T00:00:00.000Z",
  ends_at: "2022-07-31T00:00:00.000Z",
  prices: [],
  ...overrides,
})

describe("native Admin price list create and reads", () => {
  // The holders the pinned bodies close over, refilled before every body the way upstream's
  // beforeAll plus dbUtils.snapshot() (spec 71-114) refills them.
  const pricelist1 = {}
  const pricelist2 = {}
  let prior

  async function listed() {
    // The route caps a page at 100 rows (lists.sql:501), which is far above this tenant's registry.
    const {data} = await api.get(`${lists}?limit=100`, adminHeaders)
    // count is the filtered total, so a short page would hide rows the pinned counts assert on.
    assert.equal(data.price_lists.length, data.count,
      "Price-list page must cover the whole result before a sweep")
    return data.price_lists
  }

  // spec 211 pins toHaveLength(2), so the registry has to hold exactly the two upstream rows.
  async function sweep() {
    for (const {id} of await listed()) {
      if (id) await api.delete(`${lists}/${id}`, tolerant)
    }
  }

  async function seed(body, target) {
    const {data} = await api.post(lists, body, adminHeaders)
    const doc = data.price_list
    // Divergence 1: this route must answer the Medusa envelope for a Medusa-shaped body.
    assert.ok(doc?.id, "Market must file a Medusa-shaped price list under price_list")
    Object.assign(target, doc)
    return doc.id
  }

  async function reset() {
    for (const key of Object.keys(pricelist1)) delete pricelist1[key]
    for (const key of Object.keys(pricelist2)) delete pricelist2[key]
    await sweep()
    // spec 71-95: pricelist1 carries two quantity tiers. No body in this slice reads them, and a
    // tier needs a real variant price set (lists.sql:217-234), so this slice files the list without
    // them instead of inventing a product the assertions never touch.
    await seed(getPricelistFixture({title: "New sale"}), pricelist1)
    // spec 101-111: pricelist2 is the description-search target, and 50% is what q matches on.
    await seed(getPricelistFixture({title: "Another sale", description: "50% off on all items"}),
      pricelist2)
  }

  before(async () => {
    prior = await listed()
    await reset()
  })

  // The registry is shared with every other suite in this group, so hand back what this file found.
  // Market mints `pl_...` on create (lists.sql:402), so the restore is by document, not by id.
  after(async () => {
    await sweep()
    for (const row of prior) {
      await api.post(lists, {
        title: row.title, description: row.description, status: row.status,
        starts_at: row.starts_at, ends_at: row.ends_at, metadata: row.metadata ?? {},
      }, tolerant)
    }
  })

  beforeEach(reset)

  cases({api: searchClient(api), adminHeaders, pricelist1, pricelist2})
})
