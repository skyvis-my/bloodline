// Native Admin shipping-option contract slice. The two bodies below are byte-exact copies of the
// Medusa v2.25.6 fulfillment module-service spec at commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9, pinned
// in shipping-option.ranges.json and verified against the git objects by source-check.mjs here.
// Do not edit the pinned region: shipping-option.test.mjs supplies service, providerId and
// generateCreateShippingOptionsData, and owns all setup, filtering and teardown over Admin HTTP.
import {it} from "node:test"
import {expect} from "expect"

export function cases({service, providerId, generateCreateShippingOptionsData})
{
        it("should list shipping options with a filter", async function () {
          const fulfillmentSet = await service.createFulfillmentSets({
            name: "test",
            type: "test-type",
            service_zones: [
              {
                name: "test",
              },
            ],
          })

          const shippingProfile = await service.createShippingProfiles({
            name: "test",
            type: "default",
          })

          const [shippingOption1] = await service.createShippingOptions([
            generateCreateShippingOptionsData({
              service_zone_id: fulfillmentSet.service_zones[0].id,
              shipping_profile_id: shippingProfile.id,
              provider_id: providerId,
              rules: [
                {
                  attribute: "test-attribute",
                  operator: "in",
                  value: ["test"],
                },
              ],
            }),
            generateCreateShippingOptionsData({
              service_zone_id: fulfillmentSet.service_zones[0].id,
              shipping_profile_id: shippingProfile.id,
              provider_id: providerId,
              rules: [
                {
                  attribute: "test-attribute",
                  operator: "eq",
                  value: "test",
                },
                {
                  attribute: "test-attribute2.options",
                  operator: "in",
                  value: ["test", "test2"],
                },
              ],
            }),
          ])

          const listedOptions = await service.listShippingOptions({
            name: shippingOption1.name,
          })

          expect(listedOptions).toHaveLength(1)
          expect(listedOptions[0].id).toEqual(shippingOption1.id)
        })
          it("should update a collection of shipping options", async () => {
            const fulfillmentSet = await service.createFulfillmentSets({
              name: "test",
              type: "test-type",
            })
            const serviceZone = await service.createServiceZones({
              name: "test",
              fulfillment_set_id: fulfillmentSet.id,
            })
            const shippingProfile = await service.createShippingProfiles({
              name: "test",
              type: "default",
            })

            const shippingOptionData = [
              generateCreateShippingOptionsData({
                service_zone_id: serviceZone.id,
                shipping_profile_id: shippingProfile.id,
                provider_id: providerId,
              }),
              generateCreateShippingOptionsData({
                service_zone_id: serviceZone.id,
                shipping_profile_id: shippingProfile.id,
                provider_id: providerId,
              }),
            ]

            const shippingOptions =
              await service.createShippingOptions(shippingOptionData)

            const updateData = [
              {
                id: shippingOptions[0].id,
                name: "updated-test",
                price_type: "calculated",
                service_zone_id: serviceZone.id,
                shipping_profile_id: shippingProfile.id,
                provider_id: providerId,
                type: {
                  code: "updated-test",
                  description: "updated-test",
                  label: "updated-test",
                },
                data: {
                  amount: 2000,
                },
                rules: [
                  {
                    attribute: "new-test",
                    operator: "eq",
                    value: "new-test",
                  },
                ],
              },
              {
                id: shippingOptions[1].id,
                name: "updated-test",
                price_type: "calculated",
                service_zone_id: serviceZone.id,
                shipping_profile_id: shippingProfile.id,
                provider_id: providerId,
                type: {
                  code: "updated-test",
                  description: "updated-test",
                  label: "updated-test",
                },
                data: {
                  amount: 2000,
                },
                rules: [
                  {
                    attribute: "new-test",
                    operator: "eq",
                    value: "new-test",
                  },
                ],
              },
            ]

            const updatedShippingOption =
              await service.upsertShippingOptions(updateData)

            for (const data_ of updateData) {
              const expectedShippingOption = updatedShippingOption.find(
                (shippingOption) => shippingOption.id === data_.id
              )
              expect(expectedShippingOption).toEqual(
                expect.objectContaining({
                  id: data_.id,
                  name: data_.name,
                  price_type: data_.price_type,
                  service_zone_id: data_.service_zone_id,
                  shipping_profile_id: data_.shipping_profile_id,
                  provider_id: data_.provider_id,
                  shipping_option_type_id: expect.any(String),
                  type: expect.objectContaining({
                    id: expect.any(String),
                    code: data_.type.code,
                    description: data_.type.description,
                    label: data_.type.label,
                  }),
                  data: data_.data,
                  rules: expect.arrayContaining([
                    expect.objectContaining({
                      id: expect.any(String),
                      attribute: data_.rules[0].attribute,
                      operator: data_.rules[0].operator,
                      value: data_.rules[0].value,
                    }),
                  ]),
                })
              )
            }

            const rules = await service.listShippingOptionRules()
            expect(rules).toHaveLength(2)
            expect(rules).toEqual(
              expect.arrayContaining([
                expect.objectContaining({
                  id: updatedShippingOption[0].rules[0].id,
                }),
                expect.objectContaining({
                  id: updatedShippingOption[1].rules[0].id,
                }),
              ])
            )

            const types = await service.listShippingOptionTypes()
            expect(types).toHaveLength(4)
            expect(types).toEqual(
              expect.arrayContaining([
                expect.objectContaining({
                  code: updateData[0].type.code,
                  description: updateData[0].type.description,
                  label: updateData[0].type.label,
                }),
                expect.objectContaining({
                  code: updateData[1].type.code,
                  description: updateData[1].type.description,
                  label: updateData[1].type.label,
                }),
              ])
            )
          })
}
