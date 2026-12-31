// Host for the pinned Admin promotion rule-predicate contract: 5 upstream cases, byte for byte in
// rules-cases.mts (source-check.mjs proves it). Each case reseeds and releases its own promotion,
// because a removal that passed leaves the record without the row the next case reads.
import assert from "node:assert/strict"
import {describe, afterEach, beforeEach} from "node:test"
import {cases} from "./rules-cases.mts"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()

// promotions.spec.ts lines 80-86: the shared old_attr row every rule case compares against.
const promotionRule = {operator: "eq", attribute: "old_attr", values: ["old value"]}
const standardPromotion = {}

// promotions.spec.ts standardPromotionPayload: the fixed/each USD application method whose
// target_rules carry the same row. Only the pinned it.each block reads this payload.
const standardPromotionPayload = {
  code: "TEST",
  type: "standard",
  status: "active",
  is_automatic: true,
  campaign: {name: "test", campaign_identifier: "test-1", budget: {type: "usage", limit: 100}},
  application_method: {
    target_type: "items", type: "fixed", allocation: "each", currency_code: "usd",
    value: 100, max_quantity: 100, target_rules: [promotionRule],
  },
  rules: [promotionRule],
}

// The seed is the upstream beforeAll record (spec lines 88-107). The pinned blocks reach the rules
// through the detail response, so the seeded rule rows have to come back without a fields query.
const seed = async () => {
  const {data: {promotion: row}} = await api.post("/admin/promotions", {
    code: "TEST_ACROSS",
    type: "standard",
    status: "active",
    application_method: {
      type: "fixed",
      allocation: "across",
      target_type: "items",
      value: 100,
      target_rules: [promotionRule],
      currency_code: "usd",
    },
    rules: [promotionRule],
  }, adminHeaders)
  assert.ok(row?.id, "native refused the upstream promotion seed")
  assert.equal(row.rules?.[0]?.attribute, "old_attr", "native does not return the seeded rules")
  assert.equal(row.application_method?.target_rules?.[0]?.attribute, "old_attr",
    "native does not return the seeded target rules")
  Object.assign(standardPromotion, row)
}

const release = async () => {
  const {data} = await api.get("/admin/promotions?limit=100", adminHeaders).catch(() => ({data: {}}))
  for (const {id, code} of data.promotions ?? [])
    if (["TEST_ACROSS", "TEST_BUYGET", "TEST"].includes(code))
      await api.delete("/admin/promotions/" + id, adminHeaders).catch(() => {})
}

describe("native Admin promotion rule predicates", () => {
  beforeEach(async () => {
    await release()
    await seed()
  })
  afterEach(release)
  cases({api, adminHeaders, standardPromotion, standardPromotionPayload, promotionRule})
})
