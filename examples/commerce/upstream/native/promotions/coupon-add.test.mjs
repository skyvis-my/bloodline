// Host for the pinned store coupon-add contract: 4 upstream cases, byte for byte in
// coupon-add-cases.mjs (source-check.mjs proves it). The blocks post the cart and promotion bodies
// themselves; this host rebuilds the cart.spec.ts describe bindings they read and retires what each
// case minted, the job dbUtils.restore() did upstream.
import {describe, afterEach, beforeEach, before} from "node:test"
import {cases} from "./coupon-add-cases.mjs"
import {host, shippingAddressData} from "./fixture.mjs"

const h = host()
const {api, adminHeaders, appContainer, storeHeaders, region, salesChannel, product,
  updateCartPromotionsWorkflow} = h
const cart = {}
const promotion = {}
const promos = h.janitor("/admin/promotions?limit=100", "promotions", "promotions")

// cart.spec.ts lines 185-210: the active coupon the add bodies reference by code
const seed = async () => {
  await h.applyCoupon(promotion)
  await h.seedCart(cart, {
    shipping_address: shippingAddressData,
    promo_codes: [promotion.code],
  })
}

describe("native Store cart promotions", () => {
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
  cases({api, adminHeaders, appContainer, storeHeaders, shippingAddressData, region, product, cart,
    promotion, salesChannel, updateCartPromotionsWorkflow})
})
