import assert from "node:assert/strict"
import {before, describe} from "node:test"
import {directories} from "../currency/currency-fixture.mjs"
import {cases} from "../payments/payment-session-region.mjs"

const [{api, adminHeaders}] = directories()
const storeHeaders = {headers: {Authorization: "Bearer alice"}}

describe("native Store payment providers by region", () => {
  const regionWithProvider = {}
  const regionWithoutProvider = {}

  async function createRegion(name, payment_providers) {
    const {data: {region}} = await api.post("/admin/regions", {
      name, currency_code: "usd", payment_providers,
    }, adminHeaders)
    assert.ok(region?.id)
    return region
  }

  before(async () => {
    Object.assign(regionWithProvider, await createRegion("Payment region with provider", ["pp_system_default"]))
    Object.assign(regionWithoutProvider, await createRegion("Payment region without provider", []))
  })

  async function createPaymentCollection(region_id) {
    const {data: {cart}} = await api.post("/store/carts", {
      region_id, items: [{variant_id: "variant_tea", quantity: 1}],
    }, storeHeaders)
    assert.ok(cart?.id)
    const {data: {payment_collection: paymentCollection}} = await api.post(
      "/store/payment-collections", {cart_id: cart.id}, storeHeaders)
    assert.ok(paymentCollection?.id)
    return {cart, paymentCollection}
  }

  cases({api, storeHeaders, adminHeaders, regionWithProvider, regionWithoutProvider, createPaymentCollection})
})
