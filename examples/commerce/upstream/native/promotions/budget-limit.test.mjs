// Host for the pinned cart-completion limit contract: 1 upstream case, byte for byte in
// budget-limit-cases.mts (source-check.mjs proves it). The case completes three carts against one
// coupon, so the only thing the host adds is the promotion-limit.spec.ts beforeEach row.
import {describe, afterEach, beforeEach, before} from "node:test"
import {cases} from "./budget-limit-cases.mts"
import {host} from "./fixture.mjs"

const h = host()
const {api, storeHeaders, region, salesChannel, product, shippingOption} = h
const promotion = {}
const promos = h.janitor("/admin/promotions?limit=100", "promotions", "promotions")

describe("native cart completion against a promotion limit", () => {
  before(async () => {
    await h.before()
    await h.shipping()
    await promos.settle()
  })
  beforeEach(async () => {
    await promos.release()
    // promotion-limit.spec.ts lines 351-372
    await h.seedPromotion(promotion, {
      code: "LIMIT_2", type: "standard", status: "active", limit: 2,
      application_method: {type: "fixed", target_type: "items", allocation: "across", value: 100,
        currency_code: "usd"},
    })
  })
  afterEach(promos.release)
  cases({api, storeHeaders, region, salesChannel, product, shippingOption, promotion})
})
