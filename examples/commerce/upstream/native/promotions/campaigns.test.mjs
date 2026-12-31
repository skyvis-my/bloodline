// Host for the pinned Admin campaigns contract: every body and expectation is upstream's,
// byte for byte in campaigns-cases.mjs (see source-check.mjs). Only the seeded records and
// the request client come from the native market, so a case fails when native disagrees.
import assert from "node:assert/strict"
import {describe, beforeEach, after} from "node:test"
import {cases} from "./campaigns-cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()

// campaigns.spec.ts lines 11-49 and 82-125, kept field for field apart from the TypeScript
// spellings. campaign_identifier carries a per-run suffix because native stores it under a
// tenant-unique index, so a fixed string would collide with the previous case's soft-deleted row.
const run = Math.random().toString(36).substring(2, 8)
const campaignsData = [
  {
    name: "campaign 1",
    description: "test description",
    campaign_identifier: "test-1-" + run,
    starts_at: new Date("01/01/2023"),
    ends_at: new Date("01/01/2024"),
    budget: {type: "spend", limit: 1000, currency_code: "usd"},
  },
  {
    name: "campaign 2",
    description: "test description",
    campaign_identifier: "test-2-" + run,
    starts_at: new Date("01/01/2023"),
    ends_at: new Date("01/01/2024"),
    budget: {type: "usage", limit: 1000},
  },
]

const promotionData = {
  code: "TEST_" + run,
  type: "standard",
  status: "active",
  is_automatic: true,
  application_method: {
    target_type: "items",
    type: "fixed",
    allocation: "each",
    currency_code: "usd",
    value: 100,
    max_quantity: 100,
    target_rules: [{attribute: "test.test", operator: "eq", values: ["test1", "test2"]}],
  },
  rules: [{attribute: "test.test", operator: "eq", values: ["test1", "test2"]}],
}

const campaign1 = {}
const campaign2 = {}
const promotion = {}

const generatePromotionData = () => {
  const code = Math.random().toString(36).substring(7)

  return {
    code,
    type: "standard",
    status: "active",
    is_automatic: true,
    application_method: {
      target_type: "items",
      type: "fixed",
      allocation: "each",
      value: 100,
      max_quantity: 100,
      target_rules: [],
      currency_code: "usd",
    },
    rules: [],
  }
}

// Upstream seeds once in beforeAll and replays dbUtils.snapshot() per case. Native has no
// snapshot hook, so the same state is rebuilt through the public routes: the campaign table is
// cleared to the two seeded rows and the shared promotion is minted again, so a case that counts
// campaigns or lists a campaign's promotions reads exactly the upstream starting point.
const listed = async (path, key) =>
  (await api.get(path, adminHeaders).catch(() => ({data: {}}))).data?.[key] ?? []
const clear = async () => {
  for (const {id} of await listed("/admin/campaigns?limit=100", "campaigns"))
    await api.delete("/admin/campaigns/" + id, adminHeaders).catch(() => {})
  for (const {id} of await listed("/admin/promotions?limit=100", "promotions"))
    if (id.startsWith("promo_")) await api.delete("/admin/promotions/" + id, adminHeaders).catch(() => {})
}
const seed = async () => {
  await clear()
  Object.assign(campaign1, (await api.post("/admin/campaigns", campaignsData[0], adminHeaders)).data.campaign)
  Object.assign(campaign2, (await api.post("/admin/campaigns", campaignsData[1], adminHeaders)).data.campaign)
  Object.assign(promotion, (await api.post("/admin/promotions", promotionData, adminHeaders)).data.promotion)
  for (const [name, row] of [["campaign 1", campaign1], ["campaign 2", campaign2]])
    assert.equal(row.name, name, "native refused the upstream campaign seed")
  assert.ok(promotion.id, "native refused the upstream promotion seed")
}

describe("native Admin campaigns", () => {
  // Registered before cases() runs, so every pinned it() starts from the seeded pair of
  // campaigns and the shared promotion.
  beforeEach(seed)
  after(clear)
  cases({api, adminHeaders, campaign1, campaign2, promotion, generatePromotionData})
})
