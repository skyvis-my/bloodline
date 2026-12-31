// Host for the pinned Admin promotion-rules contract: 12 upstream cases, byte for byte in
// rules-cases.mjs (source-check.mjs proves it). The two error-body cases the pinned blocks compare
// field for field are kept verbatim, so the run reports the native gap instead of hiding it.
import assert from "node:assert/strict"
import {describe, afterEach, beforeEach} from "node:test"
import {cases} from "./rules-cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()

// promotions.spec.ts lines 77-107: one shared promotion whose rules and target_rules carry the
// old_attr row every case compares against. Upstream binds promotion = standardPromotion, and the
// pinned bodies only ever reach the record through the second name.
const promotionRule = {operator: "eq", attribute: "old_attr", values: ["old value"]}
const standardPromotion = {}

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
  // The pinned blocks read rules[0].id and compare the value rows, so the seeded rule has to come
  // back on the plain detail response rather than only under a fields query.
  assert.equal(row.rules?.[0]?.attribute, "old_attr", "native does not return the seeded rules")
  Object.assign(standardPromotion, row)
}

// The blocks also mint TEST_BUYGET inline, and a case that added a rule leaves it on the record,
// so both codes are released between cases the way dbUtils.restore() drops the delta.
const release = async () => {
  const {data} = await api.get("/admin/promotions?limit=100", adminHeaders)
    .catch(() => ({data: {}}))
  for (const {id, code} of data.promotions ?? [])
    if (["TEST_ACROSS", "TEST_BUYGET"].includes(code))
      await api.delete("/admin/promotions/" + id, adminHeaders).catch(() => {})
}

describe("native Admin promotion rules", () => {
  beforeEach(async () => {
    await release()
    await seed()
  })
  afterEach(release)
  cases({api, adminHeaders, standardPromotion, promotionRule})
})
