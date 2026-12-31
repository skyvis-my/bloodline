// Paired runner for the pinned Admin promotion rule-predicate contract. The same cases.mts bodies
// run against both servers, so a divergence shows up as one leg failing instead of a silent skip.
import {after,beforeEach,describe} from "node:test"
import {cases} from "./cases.mts"
import {directories} from "../../currency/currency-fixture.mjs"

const PromotionType = {STANDARD: "standard", BUYGET: "buyget"}
const PromotionStatus = {ACTIVE: "active"}

// promotions.spec.ts lines 80-86.
const promotionRule = {operator: "eq", attribute: "old_attr", values: ["old value"]}

// promotions.spec.ts standardPromotionPayload, read by the native it.each block only; the paired
// slice starts at the removal cases, so the shape is carried for the shared declaration list.
const standardPromotionPayload = {
  code: "TEST",
  type: PromotionType.STANDARD,
  status: PromotionStatus.ACTIVE,
  is_automatic: true,
  campaign: {name: "test", campaign_identifier: "test-1", budget: {type: "usage", limit: 100}},
  application_method: {
    target_type: "items", type: "fixed", allocation: "each", currency_code: "usd",
    value: 100, max_quantity: 100, target_rules: [promotionRule],
  },
  rules: [promotionRule],
}

for (const {api, name, adminHeaders} of directories()) {
  const standardPromotion = {}
  const minted = []
  async function listed() {
    const {data} = await api.get("/admin/promotions?limit=100", adminHeaders).catch(() => ({data: {}}))
    return data.promotions ?? []
  }
  // Each removal case reads a row the previous case deleted, so the shared record is rebuilt from
  // the upstream beforeAll payload every time. The codes the blocks mint inline are caught by the
  // listing rather than a response interceptor, since a deletion only has to happen once per case.
  async function clear() {
    for (const id of new Set([...minted.splice(0), ...(await listed()).map((row) => row.id)]))
      await api.delete("/admin/promotions/" + id, adminHeaders).catch(() => {})
  }
  async function seed() {
    const {data: {promotion: row}} = await api.post("/admin/promotions", {
      code: "TEST_ACROSS",
      type: PromotionType.STANDARD,
      status: PromotionStatus.ACTIVE,
      application_method: {
        type: "fixed", allocation: "across", target_type: "items", value: 100,
        target_rules: [promotionRule], currency_code: "usd",
      },
      rules: [promotionRule],
    }, adminHeaders)
    minted.push(row.id)
    Object.assign(standardPromotion, row)
  }
  describe(name + " Admin promotion rule predicates", () => {
    beforeEach(async () => {
      await clear()
      await seed()
    })
    after(clear)
    cases({api, adminHeaders, standardPromotion, standardPromotionPayload, promotionRule})
  })
}
