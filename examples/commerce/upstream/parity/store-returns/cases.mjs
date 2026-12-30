import {it} from "node:test"
import {expect} from "expect"

const RuleOperator = {EQ: "eq"}

export function cases({api,adminHeaders,order,shippingProfile,fulfillmentSet,location,item,returnShippingOption,storeHeadersWithCustomer,shippingProviderId}) {
      it("should request a return", async () => {
        let orderResult = (
          await api.get(`/admin/orders/${order.id}`, adminHeaders)
        ).data.order

        const returnReason = (
          await api.post(
            "/admin/return-reasons",
            {
              value: "return-reason-test",
              label: "Test return reason",
            },
            adminHeaders
          )
        ).data.return_reason

        let fulfillableItem = orderResult.items.find(
          (item) => item.detail.fulfilled_quantity < item.detail.quantity
        )

        await api.post(
          `/admin/orders/${order.id}/fulfillments`,
          {
            location_id: location.id,
            items: [
              {
                id: fulfillableItem.id,
                quantity: item.detail.quantity - item.detail.fulfilled_quantity,
              },
            ],
          },
          adminHeaders
        )

        orderResult = (await api.get(`/admin/orders/${order.id}`, adminHeaders))
          .data.order

        fulfillableItem = orderResult.items.find(
          (item) => item.detail.fulfilled_quantity < item.detail.quantity
        )

        expect(fulfillableItem).toBeUndefined()

        orderResult = (await api.get(`/admin/orders/${order.id}`, adminHeaders))
          .data.order

        const returnPayload = {
          order_id: order.id,
          items: [
            {
              id: order.items[0].id,
              quantity: 1,
              reason_id: returnReason.id,
              note: "This is a test note",
            },
          ],
          return_shipping: {
            option_id: returnShippingOption.id,
            price: 100,
          },
        }

        const returnResponse = (
          await api.post(
            "/store/returns",
            returnPayload,
            storeHeadersWithCustomer
          )
        ).data.return

        expect(returnResponse).toEqual(
          expect.objectContaining({
            order_id: order.id,
            items: expect.arrayContaining([
              expect.objectContaining({
                quantity: 1,
                reason_id: returnReason.id,
                note: "This is a test note",
              }),
            ]),
            shipping_methods: [
              expect.objectContaining({
                shipping_option_id: returnShippingOption.id,
                amount: 100,
              }),
            ],
          })
        )
      })
      it("should fail to request a return with a shipping option that isn't a return shipping option", async () => {
        const outboundShippingOption = (
          await api.post(
            "/admin/shipping-options",
            {
              name: "Outbound shipping",
              service_zone_id: fulfillmentSet.service_zones[0].id,
              shipping_profile_id: shippingProfile.id,
              provider_id: shippingProviderId,
              price_type: "flat",
              type: {
                label: "Test type",
                description: "Test description",
                code: "test-code",
              },
              prices: [
                {
                  currency_code: "usd",
                  amount: 0,
                },
              ],
              rules: [
                {
                  operator: RuleOperator.EQ,
                  attribute: "is_return",
                  value: "false",
                },
              ],
            },
            adminHeaders
          )
        ).data.shipping_option

        await api.post(
          `/admin/orders/${order.id}/fulfillments`,
          {
            location_id: location.id,
            items: [
              {
                id: item.id,
                quantity: item.detail.quantity - item.detail.fulfilled_quantity,
              },
            ],
          },
          adminHeaders
        )

        const response = await api
          .post(
            "/store/returns",
            {
              order_id: order.id,
              items: [
                {
                  id: order.items[0].id,
                  quantity: 1,
                },
              ],
              return_shipping: {
                option_id: outboundShippingOption.id,
              },
            },
            storeHeadersWithCustomer
          )
          .catch((e) => e.response)

        expect(response.status).toEqual(400)
        expect(response.data.message).toEqual(
          `Shipping option ${outboundShippingOption.id} isn't a return shipping option.`
        )
      })
      it("should fail to request a return with a return shipping option that has no price in the order's currency", async () => {
        const unpricedOption = (
          await api.post(
            "/admin/shipping-options",
            {
              name: "Unpriced return shipping",
              service_zone_id: fulfillmentSet.service_zones[0].id,
              shipping_profile_id: shippingProfile.id,
              provider_id: shippingProviderId,
              price_type: "flat",
              type: {
                label: "Test type",
                description: "Test description",
                code: "test-code",
              },
              prices: [],
              rules: [
                {
                  operator: RuleOperator.EQ,
                  attribute: "is_return",
                  value: "true",
                },
              ],
            },
            adminHeaders
          )
        ).data.shipping_option

        await api.post(
          `/admin/orders/${order.id}/fulfillments`,
          {
            location_id: location.id,
            items: [
              {
                id: item.id,
                quantity: item.detail.quantity - item.detail.fulfilled_quantity,
              },
            ],
          },
          adminHeaders
        )

        const response = await api
          .post(
            "/store/returns",
            {
              order_id: order.id,
              items: [
                {
                  id: order.items[0].id,
                  quantity: 1,
                },
              ],
              return_shipping: {
                option_id: unpricedOption.id,
              },
            },
            storeHeadersWithCustomer
          )
          .catch((e) => e.response)

        expect(response.status).toEqual(400)
        expect(response.data.message).toEqual(
          `Shipping option ${unpricedOption.name} does not have a price for this order`
        )
      })
}
