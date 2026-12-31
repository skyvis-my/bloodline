// Host for the pinned promotion-limit contract: 9 upstream cases, byte for byte in
// budget-cases.mjs (source-check.mjs proves it). The blocks span three promotion-limit describes,
// each of which upstream re-seeded `promotion` in its own beforeEach, so the seed follows the case
// title and the cart is built the way the suite's beforeAll built it.
import {describe, afterEach, beforeEach, before} from "node:test"
import {cases} from "./budget-cases.mjs"
import {host, shippingAddressData} from "./fixture.mjs"

const h = host()
const {api, adminHeaders, appContainer, Modules, storeHeaders, generateStoreHeaders,
  generatePublishableKey, region, salesChannel, product, shippingOption, medusaTshirtProduct,
  updateCartPromotionsWorkflow} = h
const cart = {}
const promotion = {}
const promos = h.janitor("/admin/promotions?limit=100", "promotions", "promotions")

// promotion-limit.spec.ts lines 234-255 and 622-643, selected by the case the runner is about to
// enter; the three remaining cases mint their own promotion inside the block.
const seeded = (name) => name === "should not increment used count when promotion is only added to cart"
  ? {code: "TEST_LIMIT", limit: 3, application_method: {type: "fixed", target_type: "items",
    allocation: "across", value: 100, currency_code: "usd"}}
  : {code: "UPDATE_LIMIT", limit: 10, application_method: {type: "fixed", target_type: "items",
    allocation: "across", value: 100, currency_code: "usd"}}

const seed = async (name) => {
  await h.seedPromotion(promotion, {type: "standard", status: "active", ...seeded(name)})
  await h.seedCart(cart, {
    shipping_address: shippingAddressData,
    items: [{variant_id: product.variants[0].id, quantity: 1}],
    promo_codes: [promotion.code],
  })
}

describe("native promotion limits", () => {
  before(async () => {
    await h.before()
    await h.shipping()
    await promos.settle()
  })
  beforeEach(async (t) => {
    await promos.release()
    await seed(t.name)
  })
  afterEach(promos.release)
  cases({api, adminHeaders, appContainer, Modules, storeHeaders, generateStoreHeaders,
    generatePublishableKey, shippingAddressData, region, salesChannel, product, cart, promotion,
    shippingOption, medusaTshirtProduct, updateCartPromotionsWorkflow})
})
