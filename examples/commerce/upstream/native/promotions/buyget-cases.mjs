// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 485-592
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 607-632
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 634-651
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 653-680
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 682-700
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 702-731
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 733-750
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 401-441
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 443-483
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
  standardPromotion,
  promotionRule,
  buygetApplicationMethod}) {
        it("should create a buyget promotion successfully", async () => {
          const response = await api.post(
            `/admin/promotions`,
            {
              code: "TEST",
              type: PromotionType.BUYGET,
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
                value: 100,
                max_quantity: 100,
                apply_to_quantity: 1,
                buy_rules_min_quantity: 1,
                currency_code: "usd",
                target_rules: [
                  {
                    attribute: "test.test",
                    operator: "eq",
                    values: ["test1", "test2"],
                  },
                ],
                buy_rules: [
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
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.promotion).toEqual(
            expect.objectContaining({
              id: expect.any(String),
              code: "TEST",
              type: "buyget",
              is_automatic: true,
              campaign: expect.objectContaining({
                name: "test",
                campaign_identifier: "test-1",
                budget: expect.objectContaining({
                  type: "usage",
                  limit: 100,
                }),
              }),
              application_method: expect.objectContaining({
                value: 100,
                max_quantity: 100,
                type: "fixed",
                target_type: "items",
                allocation: "each",
                apply_to_quantity: 1,
                buy_rules_min_quantity: 1,
                target_rules: [
                  expect.objectContaining({
                    operator: "eq",
                    attribute: "test.test",
                    values: expect.arrayContaining([
                      expect.objectContaining({ value: "test1" }),
                      expect.objectContaining({ value: "test2" }),
                    ]),
                  }),
                ],
                buy_rules: [
                  expect.objectContaining({
                    operator: "eq",
                    attribute: "test.test",
                    values: expect.arrayContaining([
                      expect.objectContaining({ value: "test1" }),
                      expect.objectContaining({ value: "test2" }),
                    ]),
                  }),
                ],
              }),
              rules: [
                expect.objectContaining({
                  operator: "eq",
                  attribute: "test.test",
                  values: expect.arrayContaining([
                    expect.objectContaining({ value: "test1" }),
                    expect.objectContaining({ value: "test2" }),
                  ]),
                }),
              ],
            })
          )
        })
          it("should create a buyget promotion with cheapest_first", async () => {
            const response = await api.post(
              `/admin/promotions`,
              {
                code: "BUY4PAY3",
                type: PromotionType.BUYGET,
                status: PromotionStatus.ACTIVE,
                application_method: {
                  ...buygetApplicationMethod,
                  target_selection_strategy: "cheapest_first",
                },
              },
              adminHeaders
            )

            expect(response.status).toEqual(200)
            expect(response.data.promotion).toEqual(
              expect.objectContaining({
                code: "BUY4PAY3",
                type: "buyget",
                application_method: expect.objectContaining({
                  target_selection_strategy: "cheapest_first",
                }),
              })
            )
          })
          it("should default to most_expensive_first when not set", async () => {
            const response = await api.post(
              `/admin/promotions`,
              {
                code: "BUY4PAY3_DEFAULT",
                type: PromotionType.BUYGET,
                status: PromotionStatus.ACTIVE,
                application_method: buygetApplicationMethod,
              },
              adminHeaders
            )

            expect(response.status).toEqual(200)
            expect(
              response.data.promotion.application_method
                .target_selection_strategy
            ).toEqual("most_expensive_first")
          })
          it("should throw an error when cheapest_first is set on a standard promotion", async () => {
            const { response } = await api
              .post(
                `/admin/promotions`,
                {
                  code: "STANDARD_CHEAPEST",
                  type: PromotionType.STANDARD,
                  status: PromotionStatus.ACTIVE,
                  application_method: {
                    target_type: "items",
                    type: "fixed",
                    allocation: "each",
                    value: 100,
                    max_quantity: 1,
                    currency_code: "usd",
                    target_rules: [promotionRule],
                    target_selection_strategy: "cheapest_first",
                  },
                },
                adminHeaders
              )
              .catch((e) => e)

            expect(response.status).toEqual(400)
            expect(response.data.message).toEqual(
              "application_method.target_selection_strategy 'cheapest_first' is only allowed for Promotion type of buyget"
            )
          })
          it("should throw an error when the value is unknown", async () => {
            const { response } = await api
              .post(
                `/admin/promotions`,
                {
                  code: "BUY4PAY3_UNKNOWN",
                  type: PromotionType.BUYGET,
                  status: PromotionStatus.ACTIVE,
                  application_method: {
                    ...buygetApplicationMethod,
                    target_selection_strategy: "random_first",
                  },
                },
                adminHeaders
              )
              .catch((e) => e)

            expect(response.status).toEqual(400)
          })
          it("should update target_selection_strategy on a buyget promotion", async () => {
            const buygetPromotion = (
              await api.post(
                `/admin/promotions`,
                {
                  code: "BUY4PAY3_UPDATE",
                  type: PromotionType.BUYGET,
                  status: PromotionStatus.ACTIVE,
                  application_method: buygetApplicationMethod,
                },
                adminHeaders
              )
            ).data.promotion

            const response = await api.post(
              `/admin/promotions/${buygetPromotion.id}`,
              {
                application_method: {
                  target_selection_strategy: "cheapest_first",
                },
              },
              adminHeaders
            )

            expect(response.status).toEqual(200)
            expect(
              response.data.promotion.application_method
                .target_selection_strategy
            ).toEqual("cheapest_first")
          })
          it("should throw an error when updating a standard promotion to cheapest_first", async () => {
            const { response } = await api
              .post(
                `/admin/promotions/${standardPromotion.id}`,
                {
                  application_method: {
                    target_selection_strategy: "cheapest_first",
                  },
                },
                adminHeaders
              )
              .catch((e) => e)

            expect(response.status).toEqual(400)
            expect(response.data.message).toEqual(
              "application_method.target_selection_strategy 'cheapest_first' is only allowed for Promotion type of buyget"
            )
          })
        it("should throw an error if buy_rules params are not passed", async () => {
          const { response } = await api
            .post(
              `/admin/promotions`,
              {
                code: "TEST",
                type: PromotionType.BUYGET,
                status: PromotionStatus.ACTIVE,
                is_automatic: true,
                application_method: {
                  target_type: "items",
                  type: "fixed",
                  allocation: "each",
                  value: 100,
                  max_quantity: 100,
                  currency_code: "usd",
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
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          expect(response.data.message).toEqual(
            "Invalid request: Buyget promotions require at least one buy rule and quantities to be defined"
          )
        })
        it("should throw an error if buy_rules params are not passed", async () => {
          const { response } = await api
            .post(
              `/admin/promotions`,
              {
                code: "TEST",
                type: PromotionType.BUYGET,
                status: PromotionStatus.ACTIVE,
                is_automatic: true,
                application_method: {
                  target_type: "items",
                  type: "fixed",
                  allocation: "each",
                  value: 100,
                  max_quantity: 100,
                  currency_code: "usd",
                  buy_rules: [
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
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          // expect(response.data.message).toEqual(
          //   "Target rules are required for buyget promotion type"
          // )
        })
}
