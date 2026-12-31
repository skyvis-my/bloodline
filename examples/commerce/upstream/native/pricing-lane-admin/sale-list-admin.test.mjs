// Market-only contract suite for the Admin price list sale-list write slice: an update that clears
// the window and the audience, an update that retitles a list and moves it to draft behind a customer
// group rule, a delete that reports the removed row and then answers 404, and a variant delete that
// empties the list of prices. The four bodies are byte-exact copies of Medusa v2.25.6 integration
// tests (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9), pinned in sale-list-admin.ranges.json and
// verified against the git objects by source-check.mjs in this folder.
//
// Upstream drives these bodies from one Jest file whose beforeAll posts a region, a product, a
// customer group and a two-tier price list, and whose dbUtils.snapshot() (spec 113) puts that state
// back before every body. Market keeps one persistent Postgres for the whole process, so the
// snapshot is replayed by hand, exactly the way ../../parity/price-list/run.test.mjs replays it: the
// region and shipping profile are posted once, and beforeEach rebuilds the product, the group,
// pricelist1 and pricelist1Prices (spec 97-99). Two of the four bodies destroy that state outright
// -- one deletes the list, one deletes the variant's product -- so a rebuild is not a convenience
// here, it is the only way the third and fourth bodies see what the first two left behind. The run
// is serial, which is what --test-concurrency=1 in examples/commerce/run.sh gives this group. Only
// the product and list titles are namespaced, because Market keys a product handle off its title.
// directories()[1], the Medusa reference pair, is not used here.
//
// Native divergences, each settled by the seed or by a comment rather than by edited text:
//   1. Envelope. A Medusa-shaped create answers {price_list} and the write routes answer the same
//      key, so all three update/delete bodies read data.price_list without a rewrite. The update
//      answers the sale-list document (title, type, status, starts_at, ends_at, rules) rather than
//      the catalog document, which is the difference the first two bodies are built to show.
//   2. Audience. `rules` is stored as market.pricelists.eligible_groups, an array of group ids, and
//      re-read as {"customer.groups.id": [...]}. An empty rules object therefore has to clear the
//      column rather than leave the previous audience standing, which is assertion 4 of body one.
//   3. Status. A draft list is stored as `inactive` and printed as `draft`, so body two's
//      status:"draft" survives the round trip.
//   4. Region currency. No body here prices against a region rule, so the region is seeded `usd`
//      the way upstream seeds region1 (spec 28-37) and is only carried so the create body reads the
//      same shape it does upstream.
//
// EXCLUDED from this slice, with the reason:
//   - price-list.spec.ts 118-292, 364-407, 411-520, 522-587, 589-679 and 726-757. Those rows are
//     the create/read, batch-write and batch-delete areas, already pinned by ../../parity/price-list
//     and by ../pricing/price-list-create-read, -update-delete and -batch-rules.
//   - price-list/admin/rbac.spec.ts, which belongs to the p01_rbac lane and discriminates on
//     price:* policies the single admin flag cannot express (see the header of
//     ../pricing/price-list-batch-rules.test.mjs for the full reason).
import {after, afterEach, before, beforeEach, describe} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./sale-list-admin-cases.mjs"

const [{api, adminHeaders}] = directories()
const lists = "/admin/price-lists"
// A sweep that already removed the row is a clean sweep, not a failure: body three deletes the list
// this hook is about to remove, and body four deletes the product that owns the priced variant.
const gone = {...adminHeaders, validateStatus: status => status === 200 || status === 404}
// pricelist1 as the pinned beforeAll posts it (spec 71-96), minus the variant id, which is only
// known once the product exists.
const tiers = [
  {amount: 100, currency_code: "usd", min_quantity: 1, max_quantity: 100},
  {amount: 80, currency_code: "usd", min_quantity: 101, max_quantity: 500},
]

describe("native Admin price list sale-list writes", () => {
  const region1 = {}
  const product1 = {}
  const pricelist1 = {}
  const pricelist1Prices = []
  const customerGroup1 = {}
  let profile
  let round = 0

  async function created(route, key, body) {
    const {data} = await api.post(route, body, adminHeaders)
    assert.ok(data[key]?.id, `Market must answer ${route} with the ${key} envelope`)
    return data[key]
  }

  function emptied(...targets) {
    for (const target of targets) {
      for (const key of Object.keys(target)) delete target[key]
    }
  }

  before(async () => {
    Object.assign(region1, await created("/admin/regions", "region",
      {name: "Sale list region", currency_code: "usd"}))
    profile = (await created("/admin/shipping-profiles", "shipping_profile",
      {name: "Sale list profile", type: "default"})).id
  })

  after(async () => {
    if (pricelist1.id) await api.delete(`${lists}/${pricelist1.id}`, gone)
    if (product1.id) await api.delete(`/admin/products/${product1.id}`, gone)
    if (customerGroup1.id) await api.delete(`/admin/customer-groups/${customerGroup1.id}`, gone)
    if (region1.id) await api.delete(`/admin/regions/${region1.id}`, gone)
    if (profile) await api.delete(`/admin/shipping-profiles/${profile}`, gone)
  })

  beforeEach(async (t) => {
    round += 1
    // getProductFixture (integration-tests/helpers/fixtures.ts) with a per-body title and sku, so
    // the handle Market derives from the title never collides with a soft-deleted round.
    Object.assign(product1, await created("/admin/products", "product", {
      title: `Sale list product ${round}`,
      description: "test-product-description",
      status: "draft",
      images: [{url: "test-image.png"}, {url: "test-image-2.png"}],
      options: [
        {title: "size", values: ["large", "small"}],
        {title: "color", values: ["green"]},
      ],
      variants: [{
        title: `Sale list variant ${round}`,
        sku: `slad-${round}`,
        prices: [
          {currency_code: "usd", amount: 100},
          {currency_code: "eur", amount: 45},
        ],
        options: {size: "large", color: "green"},
      }],
      shipping_profile_id: profile,
    }))
    const [{id: variant}] = product1.variants ?? []
    assert.ok(variant, "Market must echo the created variant the list prices")
    // getCustomerGroupFixture is one named group; body two rules the list onto it, so it has to
    // exist before that body posts and have to be re-posted after a round that removed it.
    Object.assign(customerGroup1, await created("/admin/customer-groups", "customer_group",
      {name: `vip-customers-${round}`, metadata: {data1: "value1"}}))
    Object.assign(pricelist1, await created(lists, "price_list", {
      title: `Sale list sale ${round}`,
      description: "Winter sale. 25% off selected items.",
      type: "sale",
      status: "active",
      starts_at: "2022-07-01T00:00:00.000Z",
      ends_at: "2022-07-31T00:00:00.000Z",
      prices: tiers.map(tier => ({...tier, variant_id: variant})),
    }))
    // spec 97-99: the same two tiers, read back as the list owns them.
    const {data} = await api.get(`${lists}/${pricelist1.id}/prices`, adminHeaders)
    if (data.prices?.length !== 2) t.diagnostic("Market did not file both seeded tiers")
    assert.equal(data.prices?.length, 2, "Market must file both seeded tiers")
    pricelist1Prices.push(...data.prices)
  })

  afterEach(async () => {
    const {id} = pricelist1
    const {id: productId} = product1
    const {id: groupId} = customerGroup1
    emptied(pricelist1, product1, customerGroup1)
    pricelist1Prices.length = 0
    // The list first: its tiers hang off the variant the product owns.
    if (id) await api.delete(`${lists}/${id}`, gone)
    if (productId) await api.delete(`/admin/products/${productId}`, gone)
    if (groupId) await api.delete(`/admin/customer-groups/${groupId}`, gone)
  })

  cases({api, adminHeaders, product1, pricelist1, pricelist1Prices, customerGroup1})
})
