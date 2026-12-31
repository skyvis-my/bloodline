// Host for the pinned automatic-promotion contract: 2 upstream cases, byte for byte in
// automatic-cases.mjs (source-check.mjs proves it). Both blocks build their own region, channel,
// product and cart, so this host carries the describe-level bindings they read and the cleanup
// dbUtils.restore() did upstream.
import {describe, afterEach, beforeEach, before} from "node:test"
import {cases} from "./automatic-cases.mjs"
import {host} from "./fixture.mjs"

const h = host()
const {api, adminHeaders, appContainer, generateStoreHeaders, generatePublishableKey,
  medusaTshirtProduct} = h
const promotion = {}
const promos = h.janitor("/admin/promotions?limit=100", "promotions", "promotions")

// promotions.spec.ts lines 88-107: the coupon the cart bodies add alongside the automatic one
const seed = async () => {
  await h.drop("promotions", promotion.id)
  await h.seedPromotion(promotion, {
    code: "TEST_ACROSS",
    type: "standard",
    status: "active",
    application_method: {
      type: "fixed",
      allocation: "across",
      target_type: "items",
      value: 100,
      target_rules: [{operator: "eq", attribute: "old_attr", values: ["old value"]}],
      currency_code: "usd",
    },
    rules: [{operator: "eq", attribute: "old_attr", values: ["old value"]}],
  })
}

describe("native automatic promotions", () => {
  before(async () => {
    await h.before()
    await seed()
    await promos.settle()
  })
  beforeEach(async () => {
    await promos.release()
    await seed()
    await promos.settle()
  })
  afterEach(promos.release)
  cases({api, adminHeaders, appContainer, generateStoreHeaders, generatePublishableKey,
    medusaTshirtProduct, promotion, shippingProfile: h.shippingProfile})
})
