// Paired runner for the pinned Admin promotion edit and delete contract. The delete case removes the
// record it was handed and two cases rename it to TEST_TWO, so the shared promotion is reseeded from
// the upstream beforeAll payload before every case on both servers.
import {after,beforeEach,describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const PromotionType = {STANDARD: "standard", BUYGET: "buyget"}
const PromotionStatus = {ACTIVE: "active"}

const promotionRule = {operator: "eq", attribute: "old_attr", values: ["old value"]}

for (const {api, name, adminHeaders} of directories()) {
  const promotion = {}
  const minted = []
  async function listed() {
    const {data} = await api.get("/admin/promotions?limit=100", adminHeaders).catch(() => ({data: {}}))
    return data.promotions ?? []
  }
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
    Object.assign(promotion, row)
  }
  describe(name + " Admin promotion edit and delete", () => {
    beforeEach(async () => {
      await clear()
      await seed()
    })
    after(clear)
    cases({api, adminHeaders, promotion, promotionRule})
  })
}
