import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,promotion,standardPromotion,promotionRule,standardPromotionPayload,buygetApplicationMethod,PromotionType,PromotionStatus}) {
        it("should throw an error if id does not exist", async () => {
          const { response } = await api
            .get(`/admin/promotions/does-not-exist`, adminHeaders)
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data.message).toEqual(
            "Promotion with id or code: does-not-exist was not found"
          )
        })
        it("should get the requested promotion by id or codde", async () => {
          let response = await api.get(
            `/admin/promotions/${promotion.id}`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.promotion).toEqual(
            expect.objectContaining({
              id: promotion.id,
            })
          )

          response = await api.get(
            `/admin/promotions/${promotion.code}`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.promotion).toEqual(
            expect.objectContaining({
              id: promotion.id,
            })
          )
        })
        it("should get the requested promotion with filtered fields and relations", async () => {
          const response = await api.get(
            `/admin/promotions/${promotion.id}?fields=id,code`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.promotion).toEqual({
            id: promotion.id,
            code: promotion.code,
          })
        })
        it("should get all promotions and its count", async () => {
          const response = await api.get(`/admin/promotions`, adminHeaders)

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(1)
          expect(response.data.promotions).toEqual([
            expect.objectContaining({
              id: expect.any(String),
            }),
          ])
        })
        it("should support search of promotions", async () => {
          await api.post(
            `/admin/promotions`,
            {
              code: "first",
              type: PromotionType.STANDARD,
              status: PromotionStatus.ACTIVE,
              application_method: {
                type: "fixed",
                target_type: "order",
                value: 100,
                currency_code: "usd",
              },
            },
            adminHeaders
          )

          const response = await api.get(
            `/admin/promotions?q=fir`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.promotions).toEqual([
            expect.objectContaining({
              code: "first",
            }),
          ])
        })
        it("should get all promotions and its count filtered", async () => {
          const response = await api.get(
            `/admin/promotions?fields=code,created_at,application_method.id`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(1)
          expect(response.data.promotions).toEqual([
            {
              id: expect.any(String),
              code: "TEST_ACROSS",
              created_at: expect.any(String),
              application_method: {
                id: expect.any(String),
              },
            },
          ])
        })
        it("should throw an error if required params are not passed", async () => {
          const { response } = await api
            .post(
              `/admin/promotions`,
              { type: PromotionType.STANDARD },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          expect(response.data.message).toEqual(
            "Invalid request: Field 'code' is required; Field 'application_method' is required"
          )
        })
        it("should throw error when an incorrect status is passed", async () => {
          const { response } = await api
            .post(
              `/admin/promotions`,
              { ...standardPromotionPayload, status: "does-not-exist" },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          expect(response.data).toEqual({
            type: "invalid_data",
            message:
              "Invalid request: Expected: 'draft, active, inactive' for field 'status', but got: 'does-not-exist'",
          })
        })
        it("should create a standard promotion successfully", async () => {
          const response = await api.post(
            `/admin/promotions`,
            standardPromotionPayload,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.promotion).toEqual(
            expect.objectContaining({
              id: expect.any(String),
              code: "TEST",
              type: "standard",
              is_automatic: true,
              campaign: expect.objectContaining({
                name: "test",
                campaign_identifier: "test-1",
                budget: expect.objectContaining({
                  currency_code: null,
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
        it("should create and update a promotion with line_item_min_quantity", async () => {
          const created = await api.post(
            `/admin/promotions`,
            {
              ...standardPromotionPayload,
              application_method: {
                ...standardPromotionPayload.application_method,
                type: "percentage",
                value: 5,
                line_item_min_quantity: 3,
              },
            },
            adminHeaders
          )

          expect(created.status).toEqual(200)
          expect(created.data.promotion.application_method).toEqual(
            expect.objectContaining({ line_item_min_quantity: 3 })
          )

          const updated = await api.post(
            `/admin/promotions/${created.data.promotion.id}`,
            { application_method: { line_item_min_quantity: null } },
            adminHeaders
          )

          expect(updated.status).toEqual(200)
          expect(updated.data.promotion.application_method).toEqual(
            expect.objectContaining({ line_item_min_quantity: null })
          )
        })
        it("should throw an error if line_item_min_quantity is passed for a non-items target type", async () => {
          const { response } = await api
            .post(
              `/admin/promotions`,
              {
                ...standardPromotionPayload,
                application_method: {
                  type: "percentage",
                  target_type: "order",
                  allocation: "across",
                  value: 5,
                  line_item_min_quantity: 3,
                },
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          expect(response.data.message).toContain(
            "application_method.line_item_min_quantity is only allowed when application_method.target_type is 'items'"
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
        it("should delete promotion successfully", async () => {
          const deleteRes = await api.delete(
            `/admin/promotions/${promotion.id}`,
            adminHeaders
          )

          expect(deleteRes.status).toEqual(200)

          const { response } = await api
            .get(`/admin/promotions/${promotion.id}`, adminHeaders)
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data.message).toEqual(
            `Promotion with id or code: ${promotion.id} was not found`
          )
        })
        it("should throw an error if id does not exist", async () => {
          const { response } = await api
            .post(
              `/admin/promotions/does-not-exist`,
              { type: PromotionType.STANDARD },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data.message).toEqual(
            `Promotion id not found: does-not-exist`
          )
        })
        it("should update a promotion successfully", async () => {
          const response = await api.post(
            `/admin/promotions/${promotion.id}`,
            {
              code: "TEST_TWO",
              application_method: { value: 200 },
              is_tax_inclusive: true,
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.promotion).toEqual(
            expect.objectContaining({
              id: expect.any(String),
              code: "TEST_TWO",
              application_method: expect.objectContaining({
                value: 200,
              }),
              is_tax_inclusive: true,
            })
          )
        })
        it("should update a buyget promotion successfully", async () => {
          const response = await api.post(
            `/admin/promotions/${promotion.id}`,
            {
              code: "TEST_TWO",
              application_method: {
                value: 200,
                buy_rules_min_quantity: 6,
              },
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.promotion).toEqual(
            expect.objectContaining({
              id: promotion.id,
              code: "TEST_TWO",
              application_method: expect.objectContaining({
                value: 200,
                buy_rules_min_quantity: 6,
              }),
            })
          )
        })
        it("should update a buyget promotion when type is passed in the payload", async () => {
          const buygetPromotion = (
            await api.post(
              `/admin/promotions`,
              {
                code: "BUYGET_UPDATE",
                type: PromotionType.BUYGET,
                status: PromotionStatus.ACTIVE,
                application_method: {
                  target_type: "items",
                  type: "fixed",
                  allocation: "each",
                  value: 100,
                  max_quantity: 100,
                  apply_to_quantity: 1,
                  buy_rules_min_quantity: 1,
                  currency_code: "usd",
                  target_rules: [promotionRule],
                  buy_rules: [promotionRule],
                },
              },
              adminHeaders
            )
          ).data.promotion

          // Buy rules already exist on the persisted promotion, so a partial
          // update that echoes back the type should not require them again.
          const response = await api.post(
            `/admin/promotions/${buygetPromotion.id}`,
            {
              type: PromotionType.BUYGET,
              status: PromotionStatus.INACTIVE,
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.promotion).toEqual(
            expect.objectContaining({
              id: buygetPromotion.id,
              type: "buyget",
              status: "inactive",
            })
          )
        })
        it("should throw error when required params are missing", async () => {
          const { response } = await api
            .post(
              `/admin/promotions/${standardPromotion.id}/rules/batch`,
              {
                create: [
                  {
                    operator: "eq",
                    values: ["new value"],
                  },
                ],
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          // expect(response.data).toEqual({
          //   type: "invalid_data",
          //   message:
          //     "attribute must be a string, attribute should not be empty",
          // })
        })
        it("should throw error when promotion does not exist", async () => {
          const { response } = await api
            .post(
              `/admin/promotions/does-not-exist/rules/batch`,
              {
                create: [
                  {
                    attribute: "new_attr",
                    operator: "eq",
                    values: ["new value"],
                  },
                ],
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data).toEqual({
            type: "not_found",
            message: "Promotion with id: does-not-exist was not found",
          })
        })
        it("should add rules to a promotion successfully", async () => {
          const response = await api.post(
            `/admin/promotions/${standardPromotion.id}/rules/batch`,
            {
              create: [
                {
                  operator: "eq",
                  attribute: "new_attr",
                  values: ["new value"],
                },
              ],
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)

          const promotion = (
            await api.get(
              `/admin/promotions/${standardPromotion.id}?fields=*rules`,
              adminHeaders
            )
          ).data.promotion

          expect(promotion).toEqual(
            expect.objectContaining({
              id: standardPromotion.id,
              rules: expect.arrayContaining([
                expect.objectContaining({
                  operator: "eq",
                  attribute: "old_attr",
                  values: [expect.objectContaining({ value: "old value" })],
                }),
                expect.objectContaining({
                  operator: "eq",
                  attribute: "new_attr",
                  values: [expect.objectContaining({ value: "new value" })],
                }),
              ]),
            })
          )
        })
        it("should throw error when required params are missing", async () => {
          const { response } = await api
            .post(
              `/admin/promotions/${standardPromotion.id}/target-rules/batch`,
              {
                create: [
                  {
                    operator: "eq",
                    values: ["new value"],
                  },
                ],
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          // expect(response.data).toEqual({
          //   type: "invalid_data",
          //   message:
          //     "attribute must be a string, attribute should not be empty",
          // })
        })
        it("should throw error when promotion does not exist", async () => {
          const { response } = await api
            .post(
              `/admin/promotions/does-not-exist/target-rules/batch`,
              {
                create: [
                  {
                    attribute: "new_attr",
                    operator: "eq",
                    values: ["new value"],
                  },
                ],
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data).toEqual({
            type: "not_found",
            message: "Promotion with id: does-not-exist was not found",
          })
        })
        it("should add target rules to a promotion successfully", async () => {
          const response = await api.post(
            `/admin/promotions/${standardPromotion.id}/target-rules/batch`,
            {
              create: [
                {
                  operator: "eq",
                  attribute: "new_attr",
                  values: ["new value"],
                },
              ],
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)

          const promotion = (
            await api.get(
              `/admin/promotions/${standardPromotion.id}`,
              adminHeaders
            )
          ).data.promotion

          expect(promotion).toEqual(
            expect.objectContaining({
              id: standardPromotion.id,
              application_method: expect.objectContaining({
                target_rules: expect.arrayContaining([
                  expect.objectContaining({
                    operator: "eq",
                    attribute: "old_attr",
                    values: [expect.objectContaining({ value: "old value" })],
                  }),
                  expect.objectContaining({
                    operator: "eq",
                    attribute: "new_attr",
                    values: [expect.objectContaining({ value: "new value" })],
                  }),
                ]),
              }),
            })
          )
        })
        it("should throw error when required params are missing", async () => {
          const { response } = await api
            .post(
              `/admin/promotions/${standardPromotion.id}/buy-rules/batch`,
              {
                create: [
                  {
                    operator: "eq",
                    values: ["new value"],
                  },
                ],
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          // expect(response.data).toEqual({
          //   type: "invalid_data",
          //   message:
          //     "attribute must be a string, attribute should not be empty",
          // })
        })
        it("should throw error when promotion does not exist", async () => {
          const { response } = await api
            .post(
              `/admin/promotions/does-not-exist/buy-rules/batch`,
              {
                create: [
                  {
                    attribute: "new_attr",
                    operator: "eq",
                    values: ["new value"],
                  },
                ],
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data).toEqual({
            type: "not_found",
            message: "Promotion with id: does-not-exist was not found",
          })
        })
        it("should throw an error when trying to add buy rules to a standard promotion", async () => {
          const { response } = await api
            .post(
              `/admin/promotions/${standardPromotion.id}/buy-rules/batch`,
              {
                create: [
                  {
                    operator: "eq",
                    attribute: "new_attr",
                    values: ["new value"],
                  },
                ],
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          expect(response.data).toEqual({
            type: "invalid_data",
            message: "Can't add buy rules to a standard promotion",
          })
        })
        it("should add buy rules to a buyget promotion successfully", async () => {
          const buyGetPromotion = (
            await api.post(
              `/admin/promotions`,
              {
                code: "TEST_BUYGET",
                type: PromotionType.BUYGET,
                application_method: {
                  type: "fixed",
                  target_type: "items",
                  allocation: "each",
                  max_quantity: 1,
                  value: 100,
                  apply_to_quantity: 1,
                  buy_rules_min_quantity: 1,
                  buy_rules: [promotionRule],
                  target_rules: [promotionRule],
                  currency_code: "usd",
                },
                rules: [promotionRule],
              },
              adminHeaders
            )
          ).data.promotion

          const response = await api.post(
            `/admin/promotions/${buyGetPromotion.id}/buy-rules/batch`,
            {
              create: [
                {
                  operator: "eq",
                  attribute: "new_attr",
                  values: ["new value"],
                },
              ],
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)

          const promotion = (
            await api.get(
              `/admin/promotions/${buyGetPromotion.id}`,
              adminHeaders
            )
          ).data.promotion

          expect(promotion).toEqual(
            expect.objectContaining({
              id: buyGetPromotion.id,
              application_method: expect.objectContaining({
                buy_rules: expect.arrayContaining([
                  expect.objectContaining({
                    operator: "eq",
                    attribute: "old_attr",
                    values: [expect.objectContaining({ value: "old value" })],
                  }),
                  expect.objectContaining({
                    operator: "eq",
                    attribute: "new_attr",
                    values: [expect.objectContaining({ value: "new value" })],
                  }),
                ]),
              }),
            })
          )
        })
        it("should throw error when promotion does not exist", async () => {
          const { response } = await api
            .post(
              `/admin/promotions/does-not-exist/rules/batch`,
              { delete: ["test-rule-id"] },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data).toEqual({
            type: "not_found",
            message: "Promotion with id: does-not-exist was not found",
          })
        })
        it("should throw error when promotion does not exist", async () => {
          const { response } = await api
            .post(
              `/admin/promotions/does-not-exist/target-rules/batch`,
              { delete: ["test-rule-id"] },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data).toEqual({
            type: "not_found",
            message: "Promotion with id: does-not-exist was not found",
          })
        })
        it("should throw error when promotion does not exist", async () => {
          const { response } = await api
            .post(
              `/admin/promotions/does-not-exist/buy-rules/batch`,
              { delete: ["test-rule-id"] },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data).toEqual({
            type: "not_found",
            message: "Promotion with id: does-not-exist was not found",
          })
        })
        it("should throw error when promotion does not exist", async () => {
          const { response } = await api
            .post(
              `/admin/promotions/does-not-exist/rules/batch`,
              {
                update: [
                  {
                    id: standardPromotion.rules[0].id,
                    attribute: "new_attr",
                    operator: "eq",
                    values: ["new value"],
                  },
                ],
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data).toEqual({
            type: "not_found",
            message: "Promotion with id: does-not-exist was not found",
          })
        })
        it("should throw error when promotion rule id does not exist", async () => {
          const { response } = await api
            .post(
              `/admin/promotions/${standardPromotion.id}/rules/batch`,
              {
                update: [
                  {
                    id: "does-not-exist",
                    attribute: "new_attr",
                    operator: "eq",
                    values: ["new value"],
                  },
                ],
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          expect(response.data).toEqual({
            type: "invalid_data",
            message: "Promotion rules with id - does-not-exist not found",
          })
        })
        it("should throw error when ruleType is invalid", async () => {
          const { response } = await api
            .get(
              `/admin/promotions/rule-attribute-options/does-not-exist`,
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          expect(response.data).toEqual({
            type: "invalid_data",
            message: "Invalid param rule_type (does-not-exist)",
          })
        })
        it("return all rule attributes for a valid ruleType", async () => {
          const response = await api.get(
            `/admin/promotions/rule-attribute-options/rules`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.attributes).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: "currency_code",
                value: "currency_code",
                label: "Currency Code",
                field_type: "select",
                required: false,
                disguised: true,
                hydrate: true,
              }),
              expect.objectContaining({
                id: "customer_group",
                value: "customer.groups.id",
                label: "Customer Group",
                required: false,
                field_type: "multiselect",
              }),
              expect.objectContaining({
                id: "customer",
                value: "customer.id",
                label: "Customer",
                required: false,
                field_type: "multiselect",
              }),
              expect.objectContaining({
                id: "region",
                value: "region.id",
                label: "Region",
                required: false,
                field_type: "multiselect",
              }),
              expect.objectContaining({
                id: "country",
                value: "shipping_address.country_code",
                label: "Country",
                required: false,
                field_type: "multiselect",
              }),
              expect.objectContaining({
                id: "sales_channel",
                value: "sales_channel_id",
                label: "Sales Channel",
                required: false,
                field_type: "multiselect",
              }),
            ])
          )
        })
        it("return all product target rule attributes by default", async () => {
          const response = await api.get(
            `/admin/promotions/rule-attribute-options/target-rules`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.attributes).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: "product",
                value: "items.product.id",
                label: "Product",
                required: false,
                field_type: "multiselect",
                operators: expect.anything(),
              }),
              expect.objectContaining({
                id: "product_category",
                value: "items.product.categories.id",
                label: "Product Category",
                required: false,
                field_type: "multiselect",
                operators: expect.anything(),
              }),
              expect.objectContaining({
                id: "product_collection",
                value: "items.product.collection_id",
                label: "Product Collection",
                required: false,
                field_type: "multiselect",
                operators: expect.anything(),
              }),
              expect.objectContaining({
                id: "product_type",
                value: "items.product.type_id",
                label: "Product Type",
                required: false,
                field_type: "multiselect",
                operators: expect.anything(),
              }),
              expect.objectContaining({
                id: "product_tag",
                value: "items.product.tags.id",
                label: "Product Tag",
                required: false,
                field_type: "multiselect",
                operators: expect.anything(),
              }),
            ])
          )
        })
        it("return all target rule attributes when application method target type is shipping_methods", async () => {
          const response = await api.get(
            `/admin/promotions/rule-attribute-options/target-rules?application_method_target_type=shipping_methods`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.attributes).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: "shipping_option_type",
                value:
                  "shipping_methods.shipping_option.shipping_option_type_id",
                label: "Shipping Option Type",
                required: false,
                field_type: "multiselect",
                operators: expect.anything(),
              }),
            ])
          )
        })
        it("should throw error when ruleType is invalid", async () => {
          const { response } = await api
            .get(
              `/admin/promotions/rule-value-options/does-not-exist/region`,
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          expect(response.data).toEqual({
            type: "invalid_data",
            message: "Invalid param rule_type (does-not-exist)",
          })
        })
        it("should throw error when ruleAttributeId is invalid", async () => {
          const { response } = await api
            .get(
              `/admin/promotions/rule-value-options/rules/does-not-exist`,
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          expect(response.data).toEqual({
            type: "invalid_data",
            message: "Invalid rule attribute - does-not-exist",
          })
        })
        it("should throw 400 (not 500) when ruleAttributeId is invalid and a value filter is provided", async () => {
          const { response } = await api
            .get(
              `/admin/promotions/rule-value-options/rules/does-not-exist?value=test`,
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          expect(response.data).toEqual({
            type: "invalid_data",
            message: "Invalid rule attribute - does-not-exist",
          })
        })
}
