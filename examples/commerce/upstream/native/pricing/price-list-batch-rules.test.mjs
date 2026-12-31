// Market-only contract suite for the Admin price list batch-write slice: a batch that appends
// quantity tiers, a batch that overrides the tiers it reuses, a batch whose price carries a
// region rule instead of a bare currency, and a batch delete lane. The four bodies are byte-exact
// copies of Medusa v2.25.6 integration tests (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9),
// pinned in price-list-batch-rules.ranges.json and verified against the git objects by
// source-check.mjs in this folder.
//
// Upstream drives these bodies from a Jest container whose beforeAll posts a region, a product and
// a two-tier price list once for the file and whose dbUtils.snapshot() (spec 113) restores that
// state before every body. Market keeps one persistent Postgres for the whole process, so the
// snapshot is replayed by hand: the region and shipping profile are posted once, and beforeEach
// rebuilds the product, the list and pricelist1Prices (spec 97-99) exactly the way
// ../../parity/price-list/run.test.mjs does, with afterEach removing them again. The pinned texts
// hard-code `usd` and `eur`, so the tiers of one body cannot be distinguished from another body's
// by currency; per-body isolation comes from the rebuild, and the run is serial, which is what
// --test-concurrency=1 in examples/commerce/run.sh:284 gives this group. Only the product and list
// titles are namespaced, because Market keys a product handle off its title
// (native/admin/catalog/product_create.sql:128-131). directories()[1], the Medusa reference pair,
// is not used here.
//
// Native divergences, each settled by the seed or by a comment rather than by edited text:
//   1. Region currency. Upstream seeds region1 with currency_code `usd` (spec 28-37), but the
//      third body posts a `eur` price ruled by that region, and Market prices a currency only
//      through a live store region that carries it (lists.sql:325-327, 400) and then files a
//      region rule only when the ruled region's own currency equals the price currency
//      (lists.sql:331-334, 404) -- an `usd` region1 therefore refuses that create outright. This
//      seed names `eur` for region1 instead. No pinned body reads region1.currency_code; the
//      bodies only pass region1.id into a rule and compare it back, and Market answers the region
//      document with that id (native/admin/pricing/
//      stores.sql:541) and reports the rule verbatim as {attribute:"region_id", value:<id>}
//      (lists.sql:96-101).
//   2. Envelope. A Medusa-shaped create answers {price_list} (lists.sql:469) and the collection
//      answers {prices,count,limit,offset} (lists.sql:597-599) with default fields including
//      price_set and price_rules (lists.sql:558-560), so neither key rewrite that ./tax-rate-read-
//      cases.mjs needs applies here. price_set.variant.id is the variant id that was filed
//      (lists.sql:98-99), which is the identity all four bodies assert on.
//   3. Price identity. A listed price id is the tier handle tp_<variant>.<region|->.<min>[.<cur>]
//      (lists.sql:78-82,91) rather than a Medusa price_ id, and the batch delete lane takes
//      exactly that handle (lists.sql:683,686-709). The fourth body round-trips the id it listed,
//      so nothing here rewrites it; the pinned `expect.any(String)` covers either shape.
//   4. Upsert. A batch create whose handle is already taken retires the stored row before the
//      insert (lists.sql:741-746,763-766) and a distinct min_quantity appends beside it, which is
//      the override-versus-append difference the first two bodies are built to show. Because the
//      retirement happens before the inserts, the overlapping-lane 409 (lists.sql:337-345) only
//      fires on a live collision, as lists.blood pricing_lists_buckets asserts.
//   5. Amounts. `amount` is filed as the number sent (lists.sql:328) and re-read as a JSON number,
//      so 100/80/45/35/25 and 100/200 compare without the x100 scaling ./tax-rate-read-cases.mjs
//      needs for rates.
//
// EXCLUDED from this slice, with the reason:
//   - integration-tests/http/__tests__/price-list/admin/rbac.spec.ts 115-153, 155-166, 168-193 and
//     195-225. All four bodies discriminate on price policies: a role holding price_list:* but no
//     price:* must get 403 where the same role holding price:* gets 200. That split is not
//     expressible over the native HTTP surface. admin.admission.check_access is a single boolean
//     rule, `policy.admin && !actor.admin => Denied` (examples/commerce/admin/admission.blood:32-40),
//     and every price-list route carries one module-level policy, `.Extended(.Pricebatch), .Admin`
//     (examples/commerce/admin/operations.blood:259-266), so no caller can hold price_list writes
//     while lacking price writes. There is no role or policy route at all -- no /rbac/* endpoints
//     in operations.blood and no `.Rbac` policy variant (examples/commerce/guides/parity/p01_rbac/
//     00-README.md, 02-native-audit.md:8) -- and `price` is not a native resource, so a `price:*`
//     grant cannot exist even in the seed catalog (native/admin/identity/00_staff_roles.sql:11-16).
//     Two of the bodies additionally need 403 responses, which Market never answers for an admin
//     bearer; the only denial this host exercises on these routes is the non-admin one
//     (native/admin/pricing/lists.blood:6, storefront/pricing/pricebatch.blood:140-143).
//   - The remaining price-list.spec.ts rows are other agents' slices: 118-292, 314-324, 326-362,
//     364-407, 683-704 and 708-721.
import {after, afterEach, before, beforeEach, describe} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./price-list-batch-rules-cases.mjs"

const [{api, adminHeaders}] = directories()
const lists = "/admin/price-lists"
// A sweep that already removed the row is a clean sweep, not a failure.
const gone = {...adminHeaders, validateStatus: status => status === 200 || status === 404}
// pricelist1 as the pinned beforeAll posts it (spec 71-96), minus the variant id, which is only
// known once the product exists.
const tiers = [
  {amount: 100, currency_code: "usd", min_quantity: 1, max_quantity: 100},
  {amount: 80, currency_code: "usd", min_quantity: 101, max_quantity: 500},
]

describe("native Admin price list batch writes", () => {
  // The holders the bodies close over, refilled before every body the way upstream's snapshot()
  // restores pricelist1, product1, region1 and pricelist1Prices.
  const region1 = {}
  const product1 = {}
  const pricelist1 = {}
  const pricelist1Prices = []
  let profile
  let round = 0

  async function created(route, key, body) {
    const {data} = await api.post(route, body, adminHeaders)
    assert.ok(data[key]?.id, `Market must answer ${route} with the ${key} envelope`)
    return data[key]
  }

  function emptied(target) {
    for (const key of Object.keys(target)) delete target[key]
  }

  before(async () => {
    // One region and one shipping profile for the whole file: neither is rebuilt by a body, and
    // divergence 1 above is why this region is an `eur` one.
    Object.assign(region1, await created("/admin/regions", "region",
      {name: "Batch rules region", currency_code: "eur"}))
    profile = (await created("/admin/shipping-profiles", "shipping_profile",
      {name: "Batch rules profile", type: "default"})).id
  })

  after(async () => {
    if (pricelist1.id) await api.delete(`${lists}/${pricelist1.id}`, gone)
    if (product1.id) await api.delete(`/admin/products/${product1.id}`, gone)
    if (region1.id) await api.delete(`/admin/regions/${region1.id}`, gone)
    if (profile) await api.delete(`/admin/shipping-profiles/${profile}`, gone)
  })

  beforeEach(async () => {
    round += 1
    // getProductFixture (integration-tests/helpers/fixtures.ts) with a per-body title and sku, so
    // the handle Market derives from the title never collides with a soft-deleted round.
    Object.assign(product1, await created("/admin/products", "product", {
      title: `Batch rules product ${round}`,
      description: "test-product-description",
      status: "draft",
      images: [{url: "test-image.png"}, {url: "test-image-2.png"}],
      options: [
        {title: "size", values: ["large", "small"]},
        {title: "color", values: ["green"]},
      ],
      variants: [{
        title: `Batch rules variant ${round}`,
        sku: `plbr-${round}`,
        prices: [
          {currency_code: "usd", amount: 100},
          {currency_code: "eur", amount: 45},
          {currency_code: "dkk", amount: 30},
        ],
        options: {size: "large", color: "green"},
      }],
      shipping_profile_id: profile,
    }))
    const [{id: variant}] = product1.variants ?? []
    assert.ok(variant, "Market must echo the created variant the bodies price against")
    Object.assign(pricelist1, await created(lists, "price_list", {
      title: `Batch rules sale ${round}`,
      description: "Winter sale. 25% off selected items.",
      type: "sale",
      status: "active",
      starts_at: "2022-07-01T00:00:00.000Z",
      ends_at: "2022-07-31T00:00:00.000Z",
      prices: tiers.map(tier => ({...tier, variant_id: variant})),
    }))
    // spec 97-99: the same two tiers, read back as the list owns them.
    const {data} = await api.get(`${lists}/${pricelist1.id}/prices`, adminHeaders)
    assert.equal(data.prices?.length, 2, "Market must file both seeded tiers")
    pricelist1Prices.push(...data.prices)
  })

  afterEach(async () => {
    const {id} = pricelist1
    const {id: productId} = product1
    emptied(pricelist1)
    emptied(product1)
    pricelist1Prices.length = 0
    // The list first: its tiers hang off the variant the product owns.
    if (id) await api.delete(`${lists}/${id}`, gone)
    if (productId) await api.delete(`/admin/products/${productId}`, gone)
  })

  cases({api, adminHeaders, region1, product1, pricelist1, pricelist1Prices})
})
