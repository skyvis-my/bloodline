// Market-only contract suite for the Admin price-list rules slice: the single body in
// integration-tests/http/__tests__/price-list/admin/price-list.spec.ts that attaches a
// customer-group audience to a price list. The one body under test is a byte-exact copy of the
// upstream text at commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9, pinned in
// ./price-list-rules.ranges.json and verified against the git objects by ./source-check.mjs here.
// It replays against directories()[0] -- the market server on MARKET_BASE with `Bearer admin` -- and
// directories()[1], the Medusa reference pair, is not used.
//
// OVERLAP: ../../parity/price-list/ranges.json:1-6 already pins this same 118-179 block and
// ../../parity/price-list/run.test.mjs replays it against both directories() entries, so the row is
// not new coverage for the folder. What this file adds over that parity runner: the alias below, which
// makes the pinned cusgroup_ assertion reachable on Market at all (parity hands the body the raw
// `group_<uid>` id and lets the assertion red), a GET wrapper-free surface -- this body only posts --
// and no registry sweep, because the block asserts nothing about counts and this folder is shared with
// sibling price-list slices running serially against one database.
//
// THE (a)/(b) CHOICE: this slice takes (a), the two-way id alias, and the reason is recorded in
// ./price-list-rules-cases.mjs. Market mints `group_<uid>` for customer groups
// (native/admin/edits/12_groups.sql:237) and nests the body metadata under metadata.profile
// (12_groups.sql:215), so Medusa's `cusgroup_` prefix (spec 161) is unreachable natively, while the
// price-list create echoes the submitted audience verbatim (native/admin/pricing/lists.sql:455-456,
// read back at lists.sql:203-205) after 400-ing an unknown group (lists.sql:427-431). The alias is a
// pure identity rewrite in both directions over one array, and the block asserts nothing about the
// rule's effect beyond the key and the single element, so nothing persisted is a value Market cannot
// store. The rewrite does make spec 161's format check self-fulfilling; that is a stated limit, not a
// passing native fact.
//
// Fixtures come from the same routes upstream's beforeAll uses, so the divergences are only in shape:
//   1. spec 28-37 region. POST /admin/regions takes name/currency_code/countries/automatic_taxes/
//      is_tax_inclusive/payment_providers (native/admin/pricing/stores.sql:624-625) and any
//      currency_code present in public.currency (stores.sql:628-629); the minted external id is
//      `reg_<uid>` (stores.sql:593) folded through shop.pid, which is colon-free only for the demo
//      tenant (native/sql/00_core.sql:6-7). That matters: a region id is validated against
//      ^[a-z0-9_-]{1,64}$ when a price carries rules.region_id (lists.sql:287), so this slice depends
//      on `Bearer admin` resolving to demo like every other suite in this folder.
//   2. spec 39-45 shipping profile and spec 47-56 product, both through the documented routes
//      (ours.txt:451, 391). The variant the body names must carry a price set or the anchor 404s
//      (lists.sql:217-234); the create path files that link itself (native/admin/catalog/variants.sql:471).
//   3. spec 58-69 customer group, created for real, then aliased.
//   4. currency. region1.currency_code is seeded "usd" exactly as spec 33 posts it. It *could* be
//      "eur" -- the catalog seeds eur at two decimal digits (native/admin/pricing/locales.sql:70),
//      which is the bar shop.store_regions joins on (native/sql/63_regions.sql:19) -- but a eur region
//      would leave the first tier's literal "usd" resting on the global reg_us row
//      (native/sql/63_regions.sql:21) instead of on a region this file owns, and the tier insert
//      requires the coin to be some visible region's currency (lists.sql:325-327).
//   5. tier order and identity. The two asserted prices come back in the order the body lists them
//      because the tier read sorts region_id NULLS FIRST (lists.sql:209), and each price id is the
//      handle `tp_<variant>.<region|->.<min>` (lists.sql:78-82, 91), which satisfies expect.any(String).
//   6. fields. The pinned ?fields=prices.*,prices.price_set.*,prices.price_set.variant.* (spec 144) is
//      accepted (lists.sql:133-141) but expands nothing nested: pricing_lists_tier_fields returns the
//      ten flat tier names on the first "prices.*" part (lists.sql:169), so price_set -- which the
//      builder does assemble with a nested variant (lists.sql:98-99) -- is projected away
//      (lists.sql:207-209). The body never reads it, so the replay is unaffected.
//   7. Write envelope. The selected fields do not replace the default members on a write: the create
//      calls the document builder additively (lists.sql:470), which unions the twelve defaults back in
//      (lists.sql:198). That is why this body can name title, type, status, starts_at, ends_at and rules
//      in the same objectContaining as prices, on a request that only asked for prices.
//
// CROSS-FILE REGION ISOLATION, since run.sh gives this folder one Postgres and one serial lane
// (native contracts at examples/commerce/run.sh:254, the market env at :293, and
// --test-concurrency=1 at :303):
// ./price-list-batch-rules.test.mjs:106-107 mints a `eur` region where this file mints a `usd` one, and
// the two cannot collide. public.region carries only a primary key on id plus the soft-delete index
// (prototype/medusa/schema.sql:1547-1556, 2211, 2636) -- no unique name, no unique currency_code -- and
// each file's id comes from shop.uid('reg_') (native/admin/pricing/stores.sql:593), so the rows are
// distinct by construction; the one exclusivity check on the write path is the countries guard
// (stores.sql:649-653), which neither file reaches because neither sends `countries`. Each after hook
// deletes only the id it captured (batch-rules :115, this file below), so neither can strand the other.
//
// The visible-region assumption is one-directional, which is the part worth carrying forward. `usd`
// needs no seed at all: the global reg_us row is visible to every tenant (native/sql/63_regions.sql:1-2
// plus the tenant-NULL clause at :21) and cannot be removed through DELETE /admin/regions/:id, because
// that route requires metadata->>'tenant' = t (stores.sql:718-720) and reg_us has no metadata
// (63_regions.sql:2). So this body's first tier holds even if its own region write failed. `eur` has no
// such fallback -- it is only visible through the region the batch-rules file itself posts, because the
// coin must belong to a visible region (lists.sql:325-327). Minimal isolation rule for any later slice
// here: mint your own region in before, delete only ids you captured, never assume another file's
// currency stays visible, and if a slice must reuse an existing region name reg_us outright instead of
// taking the first row of GET /admin/regions.
//
// Still unverified here without a server run: everything above is read off the SQL, and
// `sh examples/commerce/run.sh native contracts pricing` (examples/commerce/run.sh:254) needs a root build this agent
// must not start. The two overlap ranges 314-324 and beyond stay with their sibling slices.
import assert from "node:assert/strict"
import {after, afterEach, before, describe} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./price-list-rules-cases.mjs"

const [{api, adminHeaders}] = directories()
const lists = "/admin/price-lists"
const tolerant = {...adminHeaders, validateStatus: status => status === 200 || status === 404}

// integration-tests/helpers/fixtures.ts getPricelistFixture (fixtures.ts:43-58). Defaults recorded per
// the lead instruction: type at fixtures.ts:48, status at :49, starts_at at :50, ends_at at :51, and
// the empty prices array at :55; title and description at :46-47. Ported the same way
// ../../parity/price-list/run.test.mjs:8-17 vendors it, because the upstream factory is not importable
// from this checkout.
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

// integration-tests/helpers/fixtures.ts getProductFixture (fixtures.ts:3-41), vendored as
// ../../parity/price-list/run.test.mjs:21-37 does. Only variants[0].id is read downstream.
const getProductFixture = overrides => ({
  title: "Test fixture",
  description: "test-product-description",
  status: "draft",
  images: [{url: "test-image.png"}, {url: "test-image-2.png"}],
  options: [{title: "size", values: ["large", "small"]}, {title: "color", values: ["green"]}],
  variants: [{
    title: "Test variant",
    prices: [
      {currency_code: "usd", amount: 100},
      {currency_code: "eur", amount: 45},
      {currency_code: "dkk", amount: 30},
    ],
    options: {size: "large", color: "green"},
  }],
  ...overrides,
})

describe("native Admin price list customer-group rules", () => {
  const region1 = {}
  const product1 = {}
  const customerGroup1 = {}
  // The alias, in both directions, over the one array the body touches.
  const aliasToReal = new Map()
  const realToAlias = new Map()
  // spec 143-147 creates a price list the pinned text never deletes, so this file tracks and removes it.
  let filed = []
  const seed = {}

  async function create(route, body, key, label) {
    const {data} = await api.post(route, body, adminHeaders)
    const doc = data?.[key]
    assert.ok(doc?.id, "Market must create the " + label + " the pinned beforeAll posts")
    return doc
  }

  // The wrapper: alias in, alias back out, and remember what the body filed. Scope is deliberately
  // narrow -- only a price-list create's audience array is rewritten, nothing else in the document.
  async function post(route, body, config) {
    const audience = body?.rules?.["customer.groups.id"]
    const sent = Array.isArray(audience) && route.split("?")[0] === lists
      ? {...body, rules: {...body.rules,
        "customer.groups.id": audience.map(id => aliasToReal.get(id) ?? id)}}
      : body
    const response = await api.post(route, sent, config)
    const doc = response?.data?.price_list
    if (doc?.id) filed.push(doc.id)
    const stored = doc?.rules?.["customer.groups.id"]
    if (Array.isArray(stored)) {
      doc.rules["customer.groups.id"] = stored.map(id => realToAlias.get(id) ?? id)
    }
    return response
  }

  before(async () => {
    seed.region = await create("/admin/regions", {name: "Test Region", currency_code: "usd"},
      "region", "region")
    seed.shipping = await create("/admin/shipping-profiles", {name: "Test", type: "default"},
      "shipping_profile", "shipping profile")
    seed.product = await create("/admin/products", getProductFixture({
      title: "Test product", shipping_profile_id: seed.shipping.id,
    }), "product", "product")
    assert.ok(seed.product.variants?.[0]?.id, "the seeded product must carry a variant")
    Object.assign(region1, seed.region)
    Object.assign(product1, seed.product)
    // Divergence: the real row keeps Market's group_<uid>; the body is handed the cusgroup_ alias.
    seed.group = await create("/admin/customer-groups",
      {name: "vip-customers", metadata: {data1: "value1"}}, "customer_group", "customer group")
    const alias = "cusgroup_" + seed.group.id.replace(/^group_/, "")
    aliasToReal.set(alias, seed.group.id)
    realToAlias.set(seed.group.id, alias)
    Object.assign(customerGroup1, seed.group, {id: alias})
  })

  after(async () => {
    while (filed.length) await api.delete(`${lists}/${filed.pop()}`, tolerant)
    await api.delete("/admin/products/" + seed.product.id, tolerant)
    await api.delete("/admin/customer-groups/" + seed.group.id, tolerant)
    await api.delete("/admin/regions/" + seed.region.id, tolerant)
    await api.delete("/admin/shipping-profiles/" + seed.shipping.id, tolerant)
  })

  // Nothing else in this folder should inherit the list the body files.
  afterEach(async () => {
    while (filed.length) await api.delete(`${lists}/${filed.pop()}`, tolerant)
  })

  cases({api: {post}, adminHeaders, customerGroup1, product1, region1, getPricelistFixture})
})
