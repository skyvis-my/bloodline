import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,region,testDraftOrder,product,inventoryItemLarge,shippingOptionHeavy,edit}) {
      it("should get a list of draft orders", async () => {
        const response = await api.get("/admin/draft-orders", adminHeaders)

        expect(response.status).toBe(200)
        expect(response.data.draft_orders).toBeDefined()
        expect(response.data.draft_orders.length).toBe(1)
        expect(response.data.draft_orders).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              email: "test@test.com",
            }),
          ])
        )
      })
      it("should create a draft order", async () => {
        const response = await api.post(
          "/admin/draft-orders",
          {
            email: "test2@test.com",
            region_id: region.id,
          },
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.draft_order.email).toBe("test2@test.com")
        expect(response.data.draft_order.region_id).toBe(region.id)
      })
      it("should create a draft order without an email or customer_id", async () => {
        const response = await api.post(
          "/admin/draft-orders",
          {
            region_id: region.id,
          },
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.draft_order.email).toBeFalsy()
        expect(response.data.draft_order.customer_id).toBeFalsy()
        expect(response.data.draft_order.region_id).toBe(region.id)
      })
      it("should get a draft order", async () => {
        const response = await api.get(
          `/admin/draft-orders/${testDraftOrder.id}`,
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.draft_order.email).toBe("test@test.com")
        expect(response.data.draft_order.region_id).toBe(region.id)
      })
      it("should update a draft order", async () => {
        const response = await api.post(
          `/admin/draft-orders/${testDraftOrder.id}`,
          {
            email: "test_new@test.com",
          },
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.draft_order.email).toBe("test_new@test.com")
      })
      it("should delete a draft order", async () => {
        const response = await api.delete(
          `/admin/draft-orders/${testDraftOrder.id}`,
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data).toEqual(
          expect.objectContaining({
            id: testDraftOrder.id,
            object: "draft-order",
            deleted: true,
          })
        )
      })
      it("should convert a draft order to an order", async () => {
        const response = await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/convert-to-order`,
          {},
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.order.status).toBe("pending")
      })
      it("should convert a draft order with a custom item (without variant_id) to an order", async () => {
        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit`,
          {},
          adminHeaders
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
          {
            items: [
              {
                title: "Custom Item",
                quantity: 2,
                unit_price: 1500,
              },
            ],
          },
          adminHeaders
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
          {},
          adminHeaders
        )

        const response = await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/convert-to-order`,
          {},
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.order.status).toBe("pending")
      })
      it("should convert a draft order with both variant items and custom items to an order", async () => {
        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit`,
          {},
          adminHeaders
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
          {
            items: [
              {
                variant_id: product.variants.find((v) => v.title === "L shirt")
                  .id,
                quantity: 1,
              },
              {
                title: "Custom Item",
                quantity: 1,
                unit_price: 2000,
              },
            ],
          },
          adminHeaders
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
          {},
          adminHeaders
        )

        let reservations = (await api.get(`/admin/reservations`, adminHeaders))
          .data.reservations

        expect(reservations.length).toBe(0)

        const response = await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/convert-to-order`,
          {},
          adminHeaders
        )

        reservations = (await api.get(`/admin/reservations`, adminHeaders)).data
          .reservations

        expect(reservations).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              inventory_item_id: inventoryItemLarge.id,
              quantity: 1,
            }),
          ])
        )

        expect(response.status).toBe(200)
        expect(response.data.order.status).toBe("pending")
      })
      it("should delete a shipping method from the draft order", async () => {
        edit = (
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            {},
            adminHeaders
          )
        ).data.draft_order_preview

        const response = await api.delete(
          `/admin/draft-orders/${testDraftOrder.id}/edit/shipping-methods/method/${edit.shipping_methods[0].id}`,
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.draft_order_preview.shipping_methods.length).toBe(
          0
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
          {},
          adminHeaders
        )

        const order = (
          await api.get(
            `/admin/draft-orders/${testDraftOrder.id}`,
            adminHeaders
          )
        ).data.draft_order

        expect(order.shipping_methods.length).toBe(0)
      })
      it("should mark an existing shipping method as custom amount when updated with a custom_amount", async () => {
        edit = (
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            {},
            adminHeaders
          )
        ).data.draft_order_preview

        const methodId = edit.shipping_methods[0].id

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/shipping-methods/method/${methodId}`,
          { custom_amount: 15 },
          adminHeaders
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
          {},
          adminHeaders
        )

        const order = (
          await api.get(
            `/admin/draft-orders/${testDraftOrder.id}?fields=+shipping_methods.amount,+shipping_methods.is_custom_amount`,
            adminHeaders
          )
        ).data.draft_order

        expect(order.shipping_methods).toEqual([
          expect.objectContaining({
            id: methodId,
            amount: 15,
            is_custom_amount: true,
          }),
        ])
      })
      it("should save metadata and description when adding a shipping method", async () => {
        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit`,
          {},
          adminHeaders
        )

        const preview = (
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/shipping-methods`,
            {
              shipping_option_id: shippingOptionHeavy.id,
              description: "Leave at the door",
              metadata: { delivery_option: "pickup" },
            },
            adminHeaders
          )
        ).data.draft_order_preview

        const addedMethod = preview.shipping_methods.find(
          (method) => method.shipping_option_id === shippingOptionHeavy.id
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
          {},
          adminHeaders
        )

        const order = (
          await api.get(
            `/admin/draft-orders/${testDraftOrder.id}?fields=+shipping_methods.metadata,+shipping_methods.description`,
            adminHeaders
          )
        ).data.draft_order

        expect(
          order.shipping_methods.find((method) => method.id === addedMethod.id)
        ).toEqual(
          expect.objectContaining({
            description: "Leave at the door",
            metadata: { delivery_option: "pickup" },
          })
        )
      })
}
