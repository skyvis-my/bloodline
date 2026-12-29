import {after,before,describe,beforeEach} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const PromotionType = {STANDARD:"standard", BUYGET:"buyget"}
const PromotionStatus = {ACTIVE:"active", INACTIVE:"inactive"}

const promotionRule = {
  operator: "eq",
  attribute: "old_attr",
  values: ["old value"],
}

const standardPromotionPayload = {
  code: "TEST",
  type: PromotionType.STANDARD,
  status: PromotionStatus.ACTIVE,
  is_automatic: true,
  campaign: {
    name: "test",
    campaign_identifier: "test-1",
    budget: {
      type: "usage",
      limit: 100,
    },
  },
  application_method: {
    target_type: "items",
    type: "fixed",
    allocation: "each",
    currency_code: "usd",
    value: 100,
    max_quantity: 100,
    target_rules: [
      {
        attribute: "test.test",
        operator: "eq",
        values: ["test1", "test2"],
      },
    ],
  },
  rules: [
    {
      attribute: "test.test",
      operator: "eq",
      values: ["test1", "test2"],
    },
  ],
}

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

// The original beforeAll seeds one standard promotion (spec lines 88-107) and
// aliases it as both the read target and the rule-batch target.
const seedPayload = {
  code: "TEST_ACROSS",
  type: PromotionType.STANDARD,
  status: PromotionStatus.ACTIVE,
  application_method: {
    type: "fixed",
    allocation: "across",
    target_type: "items",
    value: 100,
    target_rules: [promotionRule],
    currency_code: "usd",
  },
  rules: [promotionRule],
}

// The market's create path takes a single fixed/each/USD payload and keeps rules
// in its own table, so its seed sends the accepted shape and links a rule below.
const marketSeedPayload = {
  code: "TEST_ACROSS",
  type: PromotionType.STANDARD,
  status: PromotionStatus.ACTIVE,
  is_automatic: true,
  rules: [],
  application_method: {
    type: "fixed",
    target_type: "items",
    allocation: "each",
    currency_code: "usd",
    value: 100,
    max_quantity: 100,
    target_rules: [],
  },
}

for (const {api, name, adminHeaders} of directories()) {
  const market = name === "market"
  const promotion = {}
  const created = []
  let observer
  async function listed() {
    const {data} = await api.get("/admin/promotions", adminHeaders)
    return [...(data.promotions ?? []), ...(data.price_rules ?? [])].map((row) => row.id)
  }
  async function clear() {
    for (const id of new Set([...created.splice(0), ...(await listed())])) {
      await api.delete("/admin/promotions/" + id, adminHeaders).catch(() => {})
    }
  }
  // The market only accepts catalog attributes with values the store already
  // has, so the linked rule reads its first available option back.
  async function link() {
    for (const attribute of ["currency_code", "region", "customer_group", "customer"]) {
      const {data} = await api
        .get("/admin/promotions/rule-value-options/rules/" + attribute, adminHeaders)
        .catch(() => ({}))
      const value = data?.values?.[0]?.value
      if (value === undefined) continue
      await api
        .post("/admin/promotions/" + promotion.id + "/rules/batch",
          {create: [{attribute, operator: "eq", values: [value]}]}, adminHeaders)
        .catch(() => {})
      const rules = (await api
        .get("/admin/promotions/" + promotion.id + "/rules", adminHeaders)
        .catch(() => ({}))).data?.rules
      if (rules?.length) promotion.rules = rules
      return
    }
  }
  async function seed() {
    delete promotion.rules
    Object.assign(promotion,
      (await api.post("/admin/promotions", market ? marketSeedPayload : seedPayload, adminHeaders))
        .data.promotion)
    if (market) await link()
  }
  describe(name + " Admin promotions", () => {
    before(() => {
      observer = api.interceptors.response.use((response) => {
        if (response.config.method === "post" && response.config.url === "/admin/promotions") {
          const id = response.data.promotion?.id
          if (id) created.push(id)
        }
        return response
      })
    })
    beforeEach(async () => {
      await clear()
      await seed()
    })
    after(() => {
      api.interceptors.response.eject(observer)
      return clear()
    })
    cases({api, adminHeaders, promotion, standardPromotion: promotion, promotionRule,
      standardPromotionPayload, buygetApplicationMethod, PromotionType, PromotionStatus})
  })
}
