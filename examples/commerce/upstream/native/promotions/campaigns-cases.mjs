// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/http/__tests__/campaigns/admin/campaigns.spec.ts lines 131-146
//   integration-tests/http/__tests__/campaigns/admin/campaigns.spec.ts lines 148-160
//   integration-tests/http/__tests__/campaigns/admin/campaigns.spec.ts lines 162-190
//   integration-tests/http/__tests__/campaigns/admin/campaigns.spec.ts lines 194-203
//   integration-tests/http/__tests__/campaigns/admin/campaigns.spec.ts lines 205-217
//   integration-tests/http/__tests__/campaigns/admin/campaigns.spec.ts lines 219-230
//   integration-tests/http/__tests__/campaigns/admin/campaigns.spec.ts lines 234-243
//   integration-tests/http/__tests__/campaigns/admin/campaigns.spec.ts lines 245-275
//   integration-tests/http/__tests__/campaigns/admin/campaigns.spec.ts lines 279-288
//   integration-tests/http/__tests__/campaigns/admin/campaigns.spec.ts lines 290-326
//   integration-tests/http/__tests__/campaigns/admin/campaigns.spec.ts lines 330-346
//   integration-tests/http/__tests__/campaigns/admin/campaigns.spec.ts lines 350-410
// Verbatim: node examples/commerce/upstream/native/promotions/source-check.mjs proves this file
// equals git show 099ee0fc:<path> for every pinned range. Assertions are never edited here;
// only the values handed to cases({...}) come from the native host.
import {it} from "node:test"
import {expect} from "expect"
const PromotionType = {STANDARD:"standard", BUYGET:"buyget"}
const PromotionStatus = {DRAFT:"draft", ACTIVE:"active", INACTIVE:"inactive"}
const PromotionActions = {ADD:"add", REMOVE:"remove", REPLACE:"replace"}
const PromotionRuleOperator = {GTE:"gte", LTE:"lte", GT:"gt", LT:"lt", EQ:"eq", NE:"ne", IN:"in"}
const ProductStatus = {DRAFT:"draft", PUBLISHED:"published"}
const CampaignBudgetType = {SPEND:"spend", USAGE:"usage", USE_BY_ATTRIBUTE:"use_by_attribute", SPEND_BY_ATTRIBUTE:"spend_by_attribute"}

export function cases({api,
  adminHeaders,
  campaign1,
  campaign2,
  promotion,
  generatePromotionData}) {
        it("should get all campaigns and its count", async () => {
          const response = await api.get(`/admin/campaigns`, adminHeaders)

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(2)
          expect(response.data.campaigns).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: campaign1.id,
              }),
              expect.objectContaining({
                id: campaign2.id,
              }),
            ])
          )
        })
        it("should support search on campaigns", async () => {
          const response = await api.get(
            `/admin/campaigns?q=ign%202`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.campaigns).toEqual([
            expect.objectContaining({
              name: "campaign 2",
            }),
          ])
        })
        it("should get all campaigns and its count filtered", async () => {
          const response = await api.get(
            `/admin/campaigns?fields=name,created_at,budget.id`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(2)
          expect(response.data.campaigns).toEqual(
            expect.arrayContaining([
              {
                id: expect.any(String),
                name: "campaign 1",
                created_at: expect.any(String),
                budget: {
                  id: expect.any(String),
                },
              },
              {
                id: expect.any(String),
                name: "campaign 2",
                created_at: expect.any(String),
                budget: {
                  id: expect.any(String),
                },
              },
            ])
          )
        })
        it("should throw an error if id does not exist", async () => {
          const { response } = await api
            .get(`/admin/campaigns/does-not-exist`, adminHeaders)
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data.message).toEqual(
            "Campaign with id: does-not-exist was not found"
          )
        })
        it("should get the requested campaign", async () => {
          const response = await api.get(
            `/admin/campaigns/${campaign1.id}`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.campaign).toEqual(
            expect.objectContaining({
              id: campaign1.id,
            })
          )
        })
        it("should get the requested campaign with filtered fields and relations", async () => {
          const response = await api.get(
            `/admin/campaigns/${campaign1.id}?fields=name`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.campaign).toEqual({
            id: campaign1.id,
            name: campaign1.name,
          })
        })
        it("should throw an error if required params are not passed", async () => {
          const { response } = await api
            .post(`/admin/campaigns`, {}, adminHeaders)
            .catch((e) => e)

          expect(response.status).toEqual(400)
          // expect(response.data.message).toEqual(
          //   "name must be a string, name should not be empty"
          // )
        })
        it("should create a campaign successfully", async () => {
          const response = await api.post(
            `/admin/campaigns?fields=*promotions`,
            {
              name: "test",
              campaign_identifier: "test",
              starts_at: new Date("01/01/2024").toISOString(),
              ends_at: new Date("01/01/2029").toISOString(),
              budget: {
                limit: 1000,
                type: "usage",
              },
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.campaign).toEqual(
            expect.objectContaining({
              id: expect.any(String),
              name: "test",
              campaign_identifier: "test",
              starts_at: expect.any(String),
              ends_at: expect.any(String),
              budget: expect.objectContaining({
                limit: 1000,
                type: "usage",
              }),
            })
          )
        })
        it("should throw an error if id does not exist", async () => {
          const { response } = await api
            .post(`/admin/campaigns/does-not-exist`, {}, adminHeaders)
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data.message).toEqual(
            `Campaign with id "does-not-exist" not found`
          )
        })
        it("should update a campaign successfully", async () => {
          await api.post(
            `admin/campaigns/${campaign1.id}/promotions`,
            { add: [promotion.id] },
            adminHeaders
          )

          const response = await api.post(
            `/admin/campaigns/${campaign1.id}?fields=*promotions`,
            {
              name: "test-update",
              campaign_identifier: "test-update",
              budget: {
                limit: 2000,
              },
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.campaign).toEqual(
            expect.objectContaining({
              id: campaign1.id,
              name: "test-update",
              campaign_identifier: "test-update",
              budget: expect.objectContaining({
                limit: 2000,
                type: "spend",
              }),
              promotions: [
                expect.objectContaining({
                  id: promotion.id,
                }),
              ],
            })
          )
        })
        it("should delete campaign successfully", async () => {
          const deleteRes = await api.delete(
            `/admin/campaigns/${campaign1.id}`,
            adminHeaders
          )

          expect(deleteRes.status).toEqual(200)

          const { response } = await api
            .post(`/admin/campaigns/${campaign1.id}`, {}, adminHeaders)
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data.message).toEqual(
            `Campaign with id "${campaign1.id}" not found`
          )
        })
        it("should add or remove promotions from campaign", async () => {
          const promotion1 = (
            await api.post(
              `/admin/promotions`,
              generatePromotionData(),
              adminHeaders
            )
          ).data.promotion

          let response = await api.post(
            `/admin/campaigns/${campaign1.id}/promotions`,
            { add: [promotion1.id, promotion.id] },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.campaign).toEqual(
            expect.objectContaining({
              id: expect.any(String),
            })
          )

          response = await api.get(
            `/admin/promotions?campaign_id=${campaign1.id}`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.promotions).toHaveLength(2)
          expect(response.data.promotions).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: promotion1.id,
              }),
              expect.objectContaining({
                id: promotion.id,
              }),
            ])
          )

          await api.post(
            `/admin/campaigns/${campaign1.id}/promotions`,
            { remove: [promotion1.id] },
            adminHeaders
          )

          response = await api.get(
            `/admin/promotions?campaign_id=${campaign1.id}`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.promotions).toHaveLength(1)
          expect(response.data.promotions).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: promotion.id,
              }),
            ])
          )
        })
}
