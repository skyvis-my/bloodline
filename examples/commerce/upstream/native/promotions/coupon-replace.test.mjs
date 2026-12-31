// Host for the pinned coupon-replace contract: 2 upstream cases, byte for byte in
// coupon-replace-cases.mjs (source-check.mjs proves it). Neither block reads the outer promotion by
// name, but the cart.spec.ts cart they start from was built with it in promo_codes, so the host seeds
// the same coupon into the cart without handing it over.
import {describe, afterEach, beforeEach, before} from "node:test"
import {cases} from "./coupon-replace-cases.mjs"
import {host, shippingAddressData} from "./fixture.mjs"

const h = host()
const {api, adminHeaders, appContainer, storeHeaders, generateStoreHeaders, generatePublishableKey,
  product, shippingProfile, medusaTshirtProduct} = h
const cart = {}
const promos = h.janitor("/admin/promotions?limit=100", "promotions", "promotions")
const applied = {}

// cart.spec.ts lines 185-210, the coupon the beforeEach cart body carries
const seed = async () => {
  await h.applyCoupon(applied)
  await h.seedCart(cart, {shipping_address: shippingAddressData, promo_codes: [applied.code]})
}

describe("native Store coupon replacement", () => {
  before(async () => {
    await h.before()
    await promos.settle()
  })
  beforeEach(async () => {
    await promos.release()
    await seed()
  })
  afterEach(promos.release)
  cases({api, adminHeaders, appContainer, storeHeaders, generateStoreHeaders,
    generatePublishableKey, product, cart, shippingProfile, medusaTshirtProduct})
})
