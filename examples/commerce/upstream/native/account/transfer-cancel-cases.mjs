import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,order,customer,storeHeaders,user,signInToken}) {
      it("should cancel an order transfer request from admin successfully", async () => {
        await api.post(
          `/admin/orders/${order.id}/transfer`,
          {
            customer_id: customer.id,
          },
          adminHeaders
        )

        await api.get(
          `/admin/orders/${order.id}?fields=+customer_id,+email`,
          adminHeaders
        )

        let orderPreviewResult = (
          await api.get(`/admin/orders/${order.id}/preview`, adminHeaders)
        ).data.order

        expect(orderPreviewResult).toEqual(
          expect.objectContaining({
            customer_id: customer.id,
            order_change: expect.objectContaining({
              change_type: "transfer",
              status: "requested",
              requested_by: user.id,
            }),
          })
        )

        await api.post(
          `/admin/orders/${order.id}/transfer/cancel`,
          {},
          adminHeaders
        )

        orderPreviewResult = (
          await api.get(`/admin/orders/${order.id}/preview`, adminHeaders)
        ).data.order

        expect(orderPreviewResult.order_change).not.toBeDefined()

        const orderChangesResult = (
          await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
        ).data.order_changes

        expect(orderChangesResult.length).toEqual(0)
      })
      it("should cancel a customer transfer request as an admin", async () => {
        await api.post(
          `/store/orders/${order.id}/transfer/request`,
          {},
          {
            headers: {
              authorization: `Bearer ${signInToken}`,
              ...storeHeaders.headers,
            },
          }
        )

        let orderChanges = (
          await api.get(
            `/admin/orders/${order.id}/changes?fields=*actions`,
            adminHeaders
          )
        ).data.order_changes

        expect(orderChanges.length).toEqual(1)
        expect(orderChanges[0]).toEqual(
          expect.objectContaining({
            change_type: "transfer",
            status: "requested",
            requested_by: customer.id,
            created_by: customer.id,
            confirmed_by: null,
            confirmed_at: null,
            declined_by: null,
            actions: expect.arrayContaining([
              expect.objectContaining({
                version: 2,
                action: "TRANSFER_CUSTOMER",
                reference: "customer",
                reference_id: customer.id,
                details: expect.objectContaining({
                  original_email: "tony@stark-industries.com",
                }),
              }),
            ]),
          })
        )

        // Admin cancels the transfer request
        await api.post(
          `/admin/orders/${order.id}/transfer/cancel`,
          {},
          adminHeaders
        )

        orderChanges = (
          await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
        ).data.order_changes

        expect(orderChanges.length).toEqual(0)
      })
      it("customer should be able to cancel their own transfer request", async () => {
        await api.post(
          `/store/orders/${order.id}/transfer/request`,
          {},
          {
            headers: {
              authorization: `Bearer ${signInToken}`,
              ...storeHeaders.headers,
            },
          }
        )

        let orderChanges = (
          await api.get(
            `/admin/orders/${order.id}/changes?fields=*actions`,
            adminHeaders
          )
        ).data.order_changes

        expect(orderChanges.length).toEqual(1)
        expect(orderChanges[0]).toEqual(
          expect.objectContaining({
            change_type: "transfer",
            status: "requested",
            requested_by: customer.id,
            created_by: customer.id,
            confirmed_by: null,
            confirmed_at: null,
            declined_by: null,
            actions: expect.arrayContaining([
              expect.objectContaining({
                version: 2,
                action: "TRANSFER_CUSTOMER",
                reference: "customer",
                reference_id: customer.id,
                details: expect.objectContaining({
                  original_email: "tony@stark-industries.com",
                }),
              }),
            ]),
          })
        )

        await api.post(
          `/store/orders/${order.id}/transfer/cancel`,
          {},
          {
            headers: {
              authorization: `Bearer ${signInToken}`,
              ...storeHeaders.headers,
            },
          }
        )

        orderChanges = (
          await api.get(
            `/admin/orders/${order.id}/changes?fields=*actions`,
            adminHeaders
          )
        ).data.order_changes

        expect(orderChanges.length).toEqual(0)
      })
}
