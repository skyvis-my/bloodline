// Host for the pinned promotion-stacking contract: 5 upstream cases, byte for byte in
// stacking-cases.mjs (source-check.mjs proves it). Every case builds its own products and cart, so
// the host hands over the cart.spec.ts describe bindings and releases what each case minted.
import {describe, afterEach, beforeEach, before} from "node:test"
import {cases} from "./stacking-cases.mjs"
import {host, shippingAddressData} from "./fixture.mjs"

const h = host()
const {api, adminHeaders, storeHeaders, storeHeadersWithCustomer, region, salesChannel,
  shippingProfile} = h
const cart = {}
const promotion = {}
const promos = h.janitor("/admin/promotions?limit=100", "promotions", "promotions")

describe("native stacked cart promotions", () => {
  before(async () => {
    await h.before()
    // The cases read the outer cart the suite's beforeEach built, coupon and address included.
    await h.applyCoupon(promotion)
    await h.seedCart(cart, {
      shipping_address: shippingAddressData,
      items: [{variant_id: h.product.variants[0].id, quantity: 1}],
      promo_codes: [promotion.code],
    }, storeHeadersWithCustomer)
    await promos.settle()
  })
  beforeEach(promos.release)
  afterEach(promos.release)
  cases({api, adminHeaders, storeHeaders, storeHeadersWithCustomer, shippingAddressData, region,
    cart, salesChannel, shippingProfile})
})
