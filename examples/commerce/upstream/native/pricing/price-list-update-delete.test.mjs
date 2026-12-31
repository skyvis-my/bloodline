// Native Admin price list mutation: the batch price update inside a price list, replayed
// byte-verbatim from Medusa v2.25.6 (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9),
// integration-tests/http/__tests__/price-list/admin/price-list.spec.ts lines 364-407, through
// ./price-list-update-delete-cases.mjs. The bodies are verified against the git objects by
// source-check.mjs in this folder.
//
// OVERLAP: ../../parity/price-list/ranges.json already pins all 17 blocks of this spec, this row
// included, and ../../parity/price-list/run.test.mjs runs them against both servers. This slice is
// the market-only contract replay; what it adds over the parity runner is the per-case seed this
// row needs -- a live eur region and a freshly created product/variant anchor -- because the
// reference price list update endpoint cannot be reused across cases.
//
// Four sibling rows of the requested group are dropped, not rewritten. Each is blocked by the
// native route itself, and pinning it would mean asserting on a value no native response carries:
//   1. 314-324 "removes configuration with update" clears starts_at, ends_at and rules through
//      POST /admin/price-lists/:id. That route accepts exactly name, description, status and
//      metadata and rejects any other member with 400 (native/admin/pricing/lists.sql:611-613), so
//      the three-field body never reaches a write. rules and the activity window have no update
//      path at all; they are only ever set on create (lists.sql:406-413).
//   2. 326-362 "updates a price list" sends title, type, starts_at, ends_at and rules -- the same
//      400. It also requires name and description to be present as strings on every patch
//      (lists.sql:612-616), so the body cannot even be reshaped into the four allowed members
//      without inventing the values it then asserts on.
//   3. 683-704 "Deletes a price list" expects the flat {id, object, deleted} document; native
//      answers {pricelist:{id,deleted:true}} (lists.sql:656). The envelope is adaptable, but the
//      follow-up 404 is not: the body asserts the message
//      "Price list with id: <id> was not found", and admin/server.blood:533-559 names a domain
//      message only for the routes it lists -- PRICELISTS_GET is absent, so a 404 there reads
//      "Resource not found" (admin/server.blood:307-323). Writing the upstream sentence in the
//      runner would test the runner.
//   4. 708-721 "Deletes a variant and ensures that prices associated with the variant are deleted
//      from PriceList" expects the list to empty. Native deliberately keeps them:
//      shop.catalog_variant_delete retires only rows with price_list_id IS NULL, "Price-list rows
//      belong to the list, not to the variant, and stay untouched"
//      (native/admin/catalog/variants.sql:505-545). The list keeps both tiers, so prices.length
//      stays 2. This is a semantic divergence, not a missing route, and it belongs in the
//      divergence ledger rather than in a pinned body.
//
// Native divergences this row does need, each carried by the runner:
//   1. Currency availability. A tier may only be priced in a coin the tenant sells in:
//      pricing_lists_insert rejects a currency outside shop.store_regions(t) (lists.sql:325-327),
//      which is live regions joined to a live 2-decimal currency (native/sql/63_regions.sql:15-20).
//      The seeded reg_us covers usd, so the runner files a eur region of its own -- with a unique
//      name, since regions are unique per tenant by country, not by currency.
//   2. Variant identity. Native mints its own variant id, and a price-list tier is anchored by
//      variant id, its external id, or the tenant-prefixed form of either
//      (lists.sql:217-235). The runner reads product.variants[0].id straight off the create
//      response, which is the value the pinned body uses.
//   3. Price identity. There is no price id in the tier document: GET /admin/price-lists/:id/prices
//      answers a handle per row, tp_<variant>.<region|->.<min_quantity> with the currency appended
//      for anything but usd (lists.sql:78-82). The pinned body only needs priceToUpdate.id to be a
//      string it can post back as an update key and expect.any(String) on read, so the handle
//      satisfies it unchanged -- and it is why a currency change re-handles the row instead of
//      editing it in place.
//   4. Numbers. amount, min_quantity and max_quantity are numeric columns rendered straight into
//      jsonb (lists.sql:91-93), so they arrive as JSON numbers and the body's amount === 80 lookup
//      and its numeric expectations hold without scaling.
//   5. Writes answer 200, not 201/204, and the batch response is {created, updated,
//      deleted:{ids,object,deleted}, price_list} (lists.sql:780-784) -- the pinned body reads none
//      of it and re-reads the collection instead, which is the shape it asserts on.
import {after, afterEach, before, beforeEach, describe} from "node:test"
import assert from "node:assert/strict"
import {randomBytes} from "node:crypto"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./price-list-update-delete-cases.mjs"

const [{api, adminHeaders}] = directories()
const lists = "/admin/price-lists"
const regions = "/admin/regions"
const currencies = "/admin/currencies"
const products = "/admin/products"
const profiles = "/admin/shipping-profiles"
// A row another sweep already removed is a clean sweep, and a currency that is already live only
// has to be live -- POST /admin/currencies is not the contract under test here.
const idempotent = config => ({...config, validateStatus: status => status < 500})

// integration-tests/helpers/fixtures.ts getPricelistFixture, transcribed without its annotation.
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
// getProductFixture from the same helper. The whole body is sent so the seed matches the upstream
// one; only the minted variant id is read downstream.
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

describe("native Admin price list batch price update", () => {
  // Holders the pinned body closes over. Upstream rebuilds them in a beforeAll that restores a
  // database snapshot per case (price-list.spec.ts:96-140), so each case gets its own product, its
  // own list and its own tier reads here, under names no other case can collide with.
  const product1 = {}
  const pricelist1 = {}
  const pricelist1Prices = []
  const made = {lists: [], products: [], regions: []}
  const fill = (target, value) => {
    for (const key of Object.keys(target)) delete target[key]
    return Object.assign(target, value)
  }

  async function seed() {
    const name = "plud-" + randomBytes(5).toString("hex")
    await api.post(currencies, {code: "eur"}, idempotent(adminHeaders))
    const euro = (await api.post(regions, {
      name: "European pricing " + name, currency_code: "eur",
    }, adminHeaders)).data.region
    assert.ok(euro?.id, "a eur region is what makes a eur-priced tier legal")
    made.regions.push(euro.id)
    const profile = (await api.post(profiles, {name: "sp-" + name, type: "default"}, adminHeaders)).data
    const product = (await api.post(products, getProductFixture({
      title: "Test product " + name,
      shipping_profile_id: profile.shipping_profile?.id ?? profile.id,
    }), adminHeaders)).data.product
    assert.ok(product?.variants?.[0]?.id, "the created variant id anchors every tier in the list")
    fill(product1, product)
    made.products.push(product.id)
    const variant = product.variants[0].id
    const list = (await api.post(lists, getPricelistFixture({
      title: "New sale " + name,
      prices: [
        {amount: 100, currency_code: "usd", variant_id: variant, min_quantity: 1, max_quantity: 100},
        {amount: 80, currency_code: "usd", variant_id: variant, min_quantity: 101, max_quantity: 500},
      ],
    }), adminHeaders)).data.price_list
    assert.ok(list?.id, "the seeded price list must be created")
    fill(pricelist1, list)
    made.lists.push(list.id)
    pricelist1Prices.length = 0
    pricelist1Prices.push(...(await api.get(`${lists}/${list.id}/prices`, adminHeaders)).data.prices)
    assert.equal(pricelist1Prices.length, 2, "both quantity tiers must read back")
    assert.ok(pricelist1Prices.some(price => price.amount === 80),
      "the body finds its subject by amount, which must arrive as a number")
  }

  async function clear() {
    while (made.lists.length) await api.delete(`${lists}/${made.lists.pop()}`, idempotent(adminHeaders))
    while (made.products.length) await api.delete(`${products}/${made.products.pop()}`, idempotent(adminHeaders))
    while (made.regions.length) await api.delete(`${regions}/${made.regions.pop()}`, idempotent(adminHeaders))
  }

  before(clear)
  beforeEach(seed)
  afterEach(clear)
  after(clear)

  cases({api, adminHeaders, product1, pricelist1, pricelist1Prices})
})
