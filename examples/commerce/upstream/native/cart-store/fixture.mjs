// Shared native host for the pinned store cart slices. The pinned bodies in *-cases.mjs are
// upstream's, byte for byte; everything they read from the outside — the client, the headers, the
// seeded region, catalog, tax rates, promotion and cart — comes from here, through the public HTTP
// routes of the market under test (COMMERCE_SUBJECT=native, MARKET_BASE from run.sh).
//
// Upstream isolates cases with dbUtils.snapshot()/restore(). One database holds this whole run, so
// the host seeds per case and retires per case instead: every record a case can observe is rebuilt
// in beforeEach and deleted in afterEach. That also removes the duplicate handle and sku that
// cart.spec.ts lines 337 and 431 both POST, which a shared catalog would otherwise reject.
//
// Nothing here substitutes a record the server refused to create. A refusal throws out of seed() so
// the case fails with the upstream body intact rather than reading a stand-in shape.
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {after as teardown, afterEach} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native", "the cart pins describe the native market")
const [{api, adminHeaders}] = directories()

// integration-tests/helpers/shipping-address-data.ts
export const shippingAddressData = {
  address_1: "test address 1", address_2: "test address 2", city: "SF",
  country_code: "US", province: "CA", postal_code: "94016",
}

// The enums the pinned bodies spell out. Values are the module defaults at the pinned commit.
export const ProductStatus = {DRAFT: "draft", PUBLISHED: "published"}
export const PriceListType = {SALE: "sale"}

// cart.spec.ts line 104 beforeAll: the t-shirt every cart case prices against, plus the dkk and eur
// amounts the region-switch cases re-resolve. Two variants because line 2002 adds both.
const tshirt = (run) => ({
  title: "Medusa T-Shirt", handle: "t-shirt-" + run, status: "published",
  options: [{title: "Size", values: ["S"]}, {title: "Color", values: ["Black", "White"]}],
  variants: ["Black", "White"].map((color) => ({
    title: "S / " + color, sku: "SHIRT-S-" + color.toUpperCase() + "-" + run,
    options: {Size: "S", Color: color}, manage_inventory: false,
    prices: [{amount: 1500, currency_code: "usd"}, {amount: 1500, currency_code: "eur"},
      {amount: 1300, currency_code: "dkk"}],
  })),
})

// integration-tests/http/__fixtures__/setup-tax-structure.ts, narrowed to the only two rates the
// pinned bodies name. A second default rate for the same country would let shop.pricing_tax_line_rate
// resolve a different code than the case asserts, so nothing unused is seeded here.
// Amounts are basis points: shop.cart_line_display divides by 100 for the rate field.
const TAX_RATES = [
  {code: "CADEFAULT", name: "CA Default Rate", country_code: "us", rate: 500},
  {code: "DK_DEF", name: "Denmark Default Rate", country_code: "dk", rate: 2500},
]

export function host() {
  const run = randomUUID().slice(0, 8)
  const region = {}, otherRegion = {}, noAutomaticRegion = {}, salesChannel = {}
  const shippingProfile = {}, product = {}, customer = {}, cart = {}, promotion = {}
  const records = {region, otherRegion, noAutomaticRegion, salesChannel, shippingProfile,
    product, customer, cart, promotion}
  // Guest and authenticated store callers must stay distinct, so the cart projection differs on
  // the subject: this is the boundary line 6793 and line 226 exercise.
  const storeHeaders = {headers: {}}
  const storeHeadersWithCustomer = {headers: {Authorization: "Bearer alice"}}
  const owned = []
  const perCase = []

  const admin = async (path, body, into) => {
    const response = await api.post("/admin/" + path, body, adminHeaders)
    assert.equal(response.status, 200, "native refused POST /admin/" + path)
    const key = into ?? Object.keys(response.data).find((name) => response.data[name]?.id)
    const row = response.data[key]
    assert.ok(row?.id, "no " + key + " id in the native response for /admin/" + path)
    owned.push([key, row.id])
    return row
  }
  const listed = async (path, key) => {
    const response = await api.get(path, adminHeaders).catch(() => ({data: {}}))
    return response.data?.[key] ?? []
  }
  const forget = async (list) => {
    const errors = []
    while (list.length) {
      const [resource, id] = list.pop()
      await api.delete("/admin/" + resource + "/" + id, adminHeaders).catch((error) => {
        if (![404, 409].includes(error.response?.status)) errors.push(error)
      })
    }
    if (errors.length) throw new AggregateError(errors, "native cart fixture cleanup failed")
  }

  const publishableKey = async () => {
    const key = await admin("api-keys", {title: "Cart " + run, type: "publishable"}, "api_key")
    perCase.push(["api-keys", key.id])
    // Native serves store routes to the key row id, and every key must read the case channel.
    await api.post("/admin/api-keys/" + key.id + "/sales-channels",
      {add: [salesChannel.id]}, adminHeaders)
    storeHeaders.headers["x-publishable-api-key"] = key.id
    storeHeadersWithCustomer.headers["x-publishable-api-key"] = key.id
    return key
  }

  // The seeded usd region and "retail" channel are the ones the passing cart suites already drive;
  // reuse them the way parity/store-carts does, and only mint a record when none exists.
  const countryRegion = async (country, currency_code, into) => {
    const rows = await listed("/admin/regions?limit=100&fields=id,name,currency_code,*countries", "regions")
    const found = rows.find((row) => row.currency_code === currency_code &&
      row.countries?.some((c) => (c.iso_2 ?? c) === country))
    if (found) {
      Object.assign(into, found)
      return into
    }
    return Object.assign(into, await admin("regions",
      {name: "Cart " + run + " " + country, currency_code, countries: [country]}, "region"))
  }

  const taxRates = async () => {
    const rows = await listed("/admin/tax-rates?limit=100", "tax_rates")
    for (const rate of TAX_RATES) {
      if (rows.some((row) => row.code === rate.code)) continue
      await admin("tax-rates", {
        id: "cart-" + rate.code.toLowerCase() + "-" + run, name: rate.name, code: rate.code,
        country: rate.country_code, rate: rate.rate, is_default: true,
      }, "taxrate")
      perCase.push(["tax-rates", "cart-" + rate.code.toLowerCase() + "-" + run])
    }
  }

  // cart.spec.ts line 185 beforeAll: the active code promotion line 914 and line 2422 read. It is
  // never automatic, so a cart without promo_codes still projects adjustments: [] as line 226 needs.
  const seedPromotion = async (body) => Object.assign(promotion, await admin("promotions", {
    type: "standard", status: "active",
    application_method: {type: "fixed", target_type: "items", allocation: "each",
      max_quantity: 1, currency_code: "usd",
      target_rules: [{attribute: "items.product_id", operator: "in", values: [product.id]}]},
    ...body,
  }, "promotion"))

  // The outer cart the POST /store/carts/:id describes re-seed in beforeEach: one t-shirt line and
  // the promo code, shipped to CA.
  const seedCart = async (extra = {}, authenticated = true) => {
    const response = await api.post("/store/carts", {
      currency_code: "usd", region_id: region.id, sales_channel_id: salesChannel.id,
      shipping_address: shippingAddressData,
      items: [{variant_id: product.variants[0].id, quantity: 1}],
      promo_codes: [promotion.code],
      ...extra,
    }, authenticated ? storeHeadersWithCustomer : storeHeaders)
    assert.ok(response.data?.cart?.id, "native refused the upstream cart body")
    return Object.assign(cart, response.data.cart)
  }

  // The unscoped active SALE list cart.spec.ts line 581 and line 2364 build per test. Retired with
  // the case: left live it would re-price every cart that expects 1500.
  const seedPriceList = async (amount, variant) => {
    const list = await admin("price-lists", {
      title: "Cart sale " + run, description: "Cart sale " + run, status: "active",
      type: PriceListType.SALE,
      prices: [{amount, currency_code: "usd", variant_id: variant ?? product.variants[0].id}],
    }, "price_list")
    perCase.push(["price-lists", list.id])
    return list
  }

  async function before() {
    Object.assign(shippingProfile, await admin("shipping-profiles",
      {name: "Cart " + run, type: "default"}, "shipping_profile"))
    const channel = await listed("/admin/sales-channels?limit=100", "sales_channels")
    const retail = channel.find((row) => row.id === "retail")
    if (retail) Object.assign(salesChannel, retail)
    else Object.assign(salesChannel, await admin("sales-channels",
      {name: "Cart " + run}, "sales_channel"))
    await countryRegion("us", "usd", region)
    assert.equal(region.currency_code, "usd", "the native us region is not the usd seed")

    const preferences = await listed("/admin/price-preferences?limit=100", "price_preferences")
    const usd = (preferences ?? []).find((row) => row.attribute === "currency_code" &&
      String(row.value).toLowerCase() === "usd")
    if (usd?.is_tax_inclusive !== true) {
      if (usd) await api.post("/admin/price-preferences/" + usd.id,
        {is_tax_inclusive: true}, adminHeaders)
      else await admin("price-preferences",
        {attribute: "currency_code", value: "usd", is_tax_inclusive: true}, "price_preference")
    }
    Object.assign(customer, (await api.get("/store/customers/me", storeHeadersWithCustomer)).data.customer)
    assert.equal(customer.email, "tony@stark-industries.com",
      "the native alice subject is not the customer line 6793 asserts")
  }

  // Every case starts from the same seeded storefront and ends with nothing of its own left behind.
  async function reset() {
    await countryRegion("us", "usd", region)
    await countryRegion("dk", "dkk", otherRegion)
    Object.assign(noAutomaticRegion, await admin("regions", {name: "Cart " + run + " no automatic",
      currency_code: "eur", countries: ["fr"], automatic_taxes: false}, "region"))
    await taxRates()
    await publishableKey()
    Object.assign(product, await admin("products", {
      ...tshirt(run), shipping_profile_id: shippingProfile.id,
      sales_channels: [{id: salesChannel.id}],
    }, "product"))
    await seedPromotion({code: "PROMOTION_APPLIED", application_method: {
      type: "fixed", target_type: "items", allocation: "each", value: 100, max_quantity: 1,
      currency_code: "usd", target_rules: [{attribute: "items.product_id", operator: "in",
        values: [product.id]}]}})
  }
  const release = async () => { await forget(perCase) }

  afterEach(release)
  teardown(async () => { await forget(owned) })

  return {api, adminHeaders, region, otherRegion, noAutomaticRegion, salesChannel, shippingProfile,
    product, customer, cart, promotion, storeHeaders, storeHeadersWithCustomer, run, admin, listed,
    records, before, reset, release, seedCart, seedPromotion, seedPriceList, publishableKey,
    shippingAddressData}
}
