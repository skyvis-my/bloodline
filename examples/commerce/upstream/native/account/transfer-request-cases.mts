import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,order,customer,storeHeaders,signInToken}) {
      it("should fail to request order transfer to a guest customer", async () => {
        const customer = (
          await api.post(
            "/admin/customers",
            {
              first_name: "guest",
              email: "guest@medusajs.com",
            },
            adminHeaders
          )
        ).data.customer

        const err = await api
          .post(
            `/admin/orders/${order.id}/transfer`,
            {
              customer_id: customer.id,
            },
            adminHeaders
          )
          .catch((e: any) => e)

        expect(err.response.status).toBe(400)
        expect(err.response.data).toEqual(
          expect.objectContaining({
            type: "invalid_data",
            message: `Cannot transfer order: ${order.id} to a guest customer account: guest@medusajs.com`,
          })
        )
      })
        it("should not allow a customer to request the order's transfer", async () => {
          const error = await api
            .post(
              `/store/orders/${order.id}/transfer/request`,
              {},
              {
                headers: {
                  authorization: `Bearer ${signInToken}`,
                  ...storeHeaders.headers,
                },
              }
            )
            .catch((e: any) => e)

          expect(error.response.status).toBe(400)
          expect(error.response.data).toEqual(
            expect.objectContaining({
              type: "not_allowed",
              message: `Order: ${order.id} belongs to a registered customer and can't be transferred by another customer`,
            })
          )

          const orderChanges = (
            await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
          ).data.order_changes

          expect(orderChanges).toHaveLength(0)
        })
        it("should allow an admin to request the order's transfer", async () => {
          await api.post(
            `/admin/orders/${order.id}/transfer`,
            { customer_id: customer.id },
            adminHeaders
          )

          const orderChanges = (
            await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
          ).data.order_changes

          expect(orderChanges).toEqual([
            expect.objectContaining({
              change_type: "transfer",
              status: "requested",
            }),
          ])
        })
        it("should not allow a customer to request the draft order's transfer or read it", async () => {
          const error = await api
            .post(
              `/store/orders/${order.id}/transfer/request`,
              {},
              {
                headers: {
                  authorization: `Bearer ${signInToken}`,
                  ...storeHeaders.headers,
                },
              }
            )
            .catch((e: any) => e)

          expect(error.response?.status).toBe(404)
          expect(error.response?.data?.order).toBeUndefined()

          const orderChanges = (
            await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
          ).data.order_changes

          expect(orderChanges).toHaveLength(0)
        })
}
