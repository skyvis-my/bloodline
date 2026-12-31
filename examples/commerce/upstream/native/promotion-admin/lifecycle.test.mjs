// Host for the pinned Admin promotion edit and delete contract: 5 upstream cases, byte for byte in
// lifecycle-cases.mjs (source-check.mjs proves it). Two cases delete the record and two rename it,
// so every case reseeds rather than inheriting a tombstone or a used-up code.
import assert from "node:assert/strict"
import {describe, afterEach, beforeEach} from "node:test"
import {cases} from "./lifecycle-cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()

// promotions.spec.ts lines 80-86, reused by the BUYGET_UPDATE record the last block mints inline.
const promotionRule = {operator: "eq", attribute: "old_attr", values: ["old value"]}
const promotion = {}

// The upstream beforeAll record (spec lines 88-107) is bound to both names there, so the edit
// blocks and the delete block act on one standard fixed/across promotion.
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
  // The update block sends application_method:{value:200} and reads the old value back, so the
  // seeded method has to be the 100 the pinned expectation replaces.
  assert.equal(row.application_method?.value, 100, "native did not seed the pinned application method")
  Object.assign(promotion, row)
}

const release = async () => {
  const {data} = await api.get("/admin/promotions?limit=100", adminHeaders).catch(() => ({data: {}}))
  for (const {id, code} of data.promotions ?? [])
    if (["TEST_ACROSS", "TEST_TWO", "BUYGET_UPDATE"].includes(code))
      await api.delete("/admin/promotions/" + id, adminHeaders).catch(() => {})
}

describe("native Admin promotion edit and delete", () => {
  beforeEach(async () => {
    await release()
    await seed()
  })
  afterEach(release)
  cases({api, adminHeaders, promotion, promotionRule})
})
