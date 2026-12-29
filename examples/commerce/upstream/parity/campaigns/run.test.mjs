import {after,before,describe,beforeEach} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const CampaignBudgetType = {SPEND: "spend", USAGE: "usage"}
const PromotionType = {STANDARD: "standard"}
const PromotionStatus = {ACTIVE: "active"}

const campaignsData = [
  {
    name: "campaign 1",
    description: "test description",
    campaign_identifier: "test-1",
    starts_at: new Date("01/01/2023"),
    ends_at: new Date("01/01/2024"),
    budget: {
      type: CampaignBudgetType.SPEND,
      limit: 1000,
      currency_code: "usd",
    },
  },
  {
    name: "campaign 2",
    description: "test description",
    campaign_identifier: "test-2",
    starts_at: new Date("01/01/2023"),
    ends_at: new Date("01/01/2024"),
    budget: {
      type: CampaignBudgetType.USAGE,
      limit: 1000,
    },
  },
]

const promotionData = {
  code: "TEST",
  type: PromotionType.STANDARD,
  status: PromotionStatus.ACTIVE,
  is_automatic: true,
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

const generatePromotionData = () => {
  const code = Math.random().toString(36).substring(7)

  return {
    code,
    type: PromotionType.STANDARD,
    status: PromotionStatus.ACTIVE,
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

for (const {api, name, adminHeaders} of directories()) {
  const campaign1 = {}
  const campaign2 = {}
  const promotion = {}
  const promotions = []
  let observer
  async function clear() {
    for (const {id} of (await api.get("/admin/campaigns", adminHeaders)).data.campaigns) {
      await api.delete("/admin/campaigns/" + id, adminHeaders)
    }
    for (const id of promotions.splice(0)) await api.delete("/admin/promotions/" + id, adminHeaders)
  }
  async function seed() {
    Object.assign(campaign1,
      (await api.post("/admin/campaigns", campaignsData[0], adminHeaders)).data.campaign)
    Object.assign(campaign2,
      (await api.post("/admin/campaigns", campaignsData[1], adminHeaders)).data.campaign)
    // This fixture only supplies an active promotion ID for campaign links.
    // The original request inside the membership case still uses Medusa's method.
    const seedPromotion = name === "market"
      ? {id:promotionData.code,rate_bps:0,minimum:0,cap:0,active:true}
      : promotionData
    Object.assign(promotion,
      (await api.post("/admin/promotions", seedPromotion, adminHeaders)).data.promotion)
  }
  describe(name + " Admin campaigns", () => {
    before(() => {
      observer = api.interceptors.response.use((response) => {
        if (response.config.method === "post" && response.config.url === "/admin/promotions") {
          const id = response.data.promotion?.id
          if (id) promotions.push(id)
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
    cases({api, adminHeaders, campaign1, campaign2, promotion, generatePromotionData})
  })
}
