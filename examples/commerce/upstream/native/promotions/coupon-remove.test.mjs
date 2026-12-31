// Host for the pinned store coupon-remove contract: 4 upstream cases, byte for byte in
// coupon-remove-cases.mjs (source-check.mjs proves it). Three blocks come from the cart suite, whose
// outer coupon is PROMOTION_APPLIED, and one from the promotions suite, whose coupon is TEST_ACROSS,
// so the seed follows the case title the way the two upstream beforeAll blocks did.
import {describe, afterEach, beforeEach, before} from "node:test"
import {cases} from "./coupon-remove-cases.mjs"
import {host, shippingAddressData} from "./fixture.mjs"

const h = host()
const {api, adminHeaders, appContainer, storeHeaders, generateStoreHeaders, generatePublishableKey,
  region, salesChannel, product, shippingProfile, medusaTshirtProduct} = h
const cart = {}
const promotion = {}
const promos = h.janitor("/admin/promotions?limit=100", "promotions", "promotions")

const coupon = (name) => name === "should add promotion and remove it from cart using delete"
  // promotions.spec.ts lines 88-107
  ? {code: "TEST_ACROSS", application_method: {
    type: "fixed", allocation: "across", target_type: "items", value: 100, currency_code: "usd",
    target_rules: [{operator: "eq", attribute: "old_attr", values: ["old value"]}],
  }, rules: [{operator: "eq", attribute: "old_attr", values: ["old value"]}]}
  // cart.spec.ts lines 185-210
  : {code: "PROMOTION_APPLIED", application_method: {
    type: "fixed", target_type: "items", allocation: "each", value: 100, max_quantity: 1,
    currency_code: "usd",
    target_rules: [{attribute: "items.product_id", operator: "in", values: [product.id]}],
  }}

const seed = async (name) => {
  await h.drop("promotions", promotion.id)
  await h.seedPromotion(promotion, {type: "standard", status: "active", ...coupon(name)})
  await h.seedCart(cart, {shipping_address: shippingAddressData, promo_codes: [promotion.code]})
}

describe("native Store coupon removal", () => {
  before(async () => {
    await h.before()
    await promos.settle()
  })
  beforeEach(async (t) => {
    await promos.release()
    await seed(t.name)
  })
  afterEach(promos.release)
  cases({api, adminHeaders, appContainer, storeHeaders, generateStoreHeaders,
    generatePublishableKey, shippingAddressData, region, product, cart, promotion, salesChannel,
    shippingProfile, medusaTshirtProduct})
})
