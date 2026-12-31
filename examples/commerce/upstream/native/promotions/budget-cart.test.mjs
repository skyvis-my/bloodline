// Host for the pinned limit-and-cart contract: 6 upstream cases, byte for byte in
// budget-cart-cases.mjs (source-check.mjs proves it). Each case completes real carts, so the records
// have to be rebuilt per case the way the suite's beforeEach blocks did; the bodies stay untouched.
import {describe, afterEach, beforeEach, before} from "node:test"
import {cases} from "./budget-cart-cases.mjs"
import {host} from "./fixture.mjs"

const h = host()
const {api, adminHeaders, appContainer, storeHeaders, generateStoreHeaders, generatePublishableKey,
  region, salesChannel, product, shippingOption, medusaTshirtProduct} = h
const promotion = {}
const campaignPromotion = {}
const promos = h.janitor("/admin/promotions?limit=100", "promotions", "promotions")
const campaigns = h.janitor("/admin/campaigns?limit=100", "campaigns", "campaigns")

// promotion-limit.spec.ts lines 234-255, 351-372 and 787-825, picked by the case about to run
const perCase = (name) => name === "should increment used count when order is completed"
  ? {code: "TEST_LIMIT", limit: 3}
  : {code: "LIMIT_2", limit: 2}

const seed = async (name) => {
  await h.seedPromotion(promotion, {
    type: "standard", status: "active", ...perCase(name),
    application_method: {type: "fixed", target_type: "items", allocation: "across", value: 100,
      currency_code: "usd"},
  })
  const {campaign} = await h.admin("campaigns", {
    name: "Test Campaign", campaign_identifier: "test-campaign",
    budget: {type: "usage", limit: 3},
  })
  await h.seedPromotion(campaignPromotion, {
    code: "CAMPAIGN_LIMIT", type: "standard", status: "active", limit: 2, campaign_id: campaign.id,
    application_method: {type: "fixed", target_type: "items", allocation: "across", value: 100,
      currency_code: "usd"},
  })
}

describe("native promotion limits on carts", () => {
  before(async () => {
    await h.before()
    await h.shipping()
    await promos.settle()
    await campaigns.settle()
  })
  beforeEach(async (t) => {
    await promos.release()
    await campaigns.release()
    await seed(t.name)
  })
  afterEach(async () => {
    await promos.release()
    await campaigns.release()
  })
  cases({api, adminHeaders, appContainer, storeHeaders, generateStoreHeaders,
    generatePublishableKey, region, salesChannel, product, shippingOption, medusaTshirtProduct,
    promotion, campaignPromotion})
})
