import {after, beforeEach, describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const path = "/admin/price-lists"

// getPricelistFixture, pinned to the upstream commit (integration-tests/helpers/fixtures.ts).
const getPricelistFixture = (overrides) => ({
  title: "Winter sales",
  description: "Winter sale. 25% off selected items.",
  type: "sale",
  status: "active",
  starts_at: "2022-07-01T00:00:00.000Z",
  ends_at: "2022-07-31T00:00:00.000Z",
  prices: [],
  ...overrides,
})

// Four bodies from the price list spec that all live on the write side of one list: the two
// POST /admin/price-lists/:id bodies, the DELETE /admin/price-lists/:id body and the variant-delete
// cascade. They are pinned here as one paired lane because they are the four rows of the spec that
// nothing else runs to completion: the update bodies need the sale-list answer rather than the
// catalog answer, the delete body needs both the reported row and the 404 that follows it, and the
// cascade body needs a product that can be destroyed under the list.
//
// Medusa restores the beforeAll snapshot between bodies; neither server here can roll back, so every
// body rebuilds the same graph and tears it down again. Two bodies destroy the graph on purpose
// (one deletes the list, one deletes the product that owns the priced variant), which is why the
// rebuild is per body rather than per file. A refused body is named on the case, not rewritten.
const getProductFixture = (overrides) => ({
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
    ],
    options: {size: "large", color: "green"},
  }],
  ...overrides,
})

for (const {api, name, adminHeaders} of directories()) {
  const region1 = {}
  const shippingProfile = {}
  const product1 = {}
  const customerGroup1 = {}
  const pricelist1 = {}
  const pricelist1Prices = []
  const products = []
  let round = 0

  const read = async route => (await api.get(route, adminHeaders).catch(() => ({data: {}}))).data
  const write = async (method, route, body) => (await api[method](route, body, adminHeaders)
    .catch(() => ({data: {}}))).data
  const fill = (target, value) => {
    for (const key of Object.keys(target)) delete target[key]
    return Object.assign(target, value ?? {})
  }

  async function seed(note) {
    const kept = async (label, key, route, body) => {
      const row = (await write("post", route, body))[key]
      if (!row?.id) note(label + " was not created")
      return row
    }
    if (!region1.id) fill(region1, await kept("region", "region", "/admin/regions",
      {name: "Test Region", currency_code: "usd"}))
    if (!shippingProfile.id) fill(shippingProfile, await kept("shipping profile", "shipping_profile",
      "/admin/shipping-profiles", {name: "Test", type: "default"}))
    if (!customerGroup1.id) fill(customerGroup1, await kept("customer group", "customer_group",
      "/admin/customer-groups", {name: "vip-customers", metadata: {data1: "value1"}}))
    // Both destroying bodies need their own copies: one deletes this list, one deletes the variant
    // this product owns, so neither record survives a full pass over the four bodies.
    round += 1
    fill(product1, await kept("product", "product", "/admin/products", getProductFixture(
      {title: `Test product ${round}`, variants: [
        {...getProductFixture({}).variants[0], title: `Test variant ${round}`}]
      , shipping_profile_id: shippingProfile.id})))
    if (product1.id) products.push(product1.id)
    const variantId = product1.variants?.[0]?.id
    fill(pricelist1, await kept("price list with two tiers", "price_list", path, getPricelistFixture({
      title: `New sale ${round}`,
      prices: [
        {amount: 100, currency_code: "usd", variant_id: variantId, min_quantity: 1, max_quantity: 100},
        {amount: 80, currency_code: "usd", variant_id: variantId, min_quantity: 101, max_quantity: 500},
      ],
    })))
    pricelist1Prices.length = 0
    pricelist1Prices.push(...((await read(path + "/" + pricelist1.id + "/prices")).prices ?? []))
    if (pricelist1.id && !pricelist1Prices.length) note("price list prices were not listed")
  }

  // Market answers the list route with both its own rows and the sale documents, so the sweep
  // covers either name before the rebuilt graph is relied on.
  async function clear() {
    const listed = await read(path)
    const rows = [...(listed.price_lists ?? []), ...(listed.pricelists ?? [])]
    for (const {id} of rows) if (id) await api.delete(path + "/" + id, adminHeaders).catch(() => {})
    while (products.length) await api.delete("/admin/products/" + products.shift(), adminHeaders)
      .catch(() => {})
  }

  describe(name + " Admin price list sale-list writes", () => {
    beforeEach(async t => {
      await clear()
      await seed(message => t.diagnostic(message))
    })
    after(clear)
    cases({api, adminHeaders, product1, pricelist1, pricelist1Prices, customerGroup1})
  })
}
