// Host for the pinned Admin buyget contract: 9 upstream cases, byte for byte in buyget-cases.mjs
// (source-check.mjs proves it). Everything the blocks post is upstream's own body, so this host only
// carries the two describe-level bindings they read plus the cleanup dbUtils.restore() did upstream.
import assert from "node:assert/strict"
import {describe, afterEach, beforeEach} from "node:test"
import {cases} from "./buyget-cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()

// promotions.spec.ts lines 77-107
const promotionRule = {operator: "eq", attribute: "old_attr", values: ["old value"]}
const standardPromotion = {}
// promotions.spec.ts lines 595-605, the application method every buyget body spreads
const buygetApplicationMethod = {
  target_type: "items",
  type: "percentage",
  allocation: "each",
  value: 100,
  max_quantity: 1,
  apply_to_quantity: 1,
  buy_rules_min_quantity: 3,
  target_rules: [promotionRule],
  buy_rules: [promotionRule],
}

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
  Object.assign(standardPromotion, row)
}

// Some automatic promotions have generated codes. Track IDs so they cannot
// discount carts in later suites, and preserve earlier suites' records.
const list = async () => (await api.get("/admin/promotions?limit=100", adminHeaders)).data.promotions
let existing

describe("native Admin buyget promotions", () => {
  beforeEach(async () => {
    existing = new Set((await list()).map(row => row.id))
    await seed()
  })
  afterEach(async () => {
    for (const row of await list()) {
      if (!existing.has(row.id)) await api.delete("/admin/promotions/" + row.id, adminHeaders)
    }
  })
  cases({api, adminHeaders, standardPromotion, promotionRule, buygetApplicationMethod})
})
