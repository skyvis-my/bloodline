import {it} from "node:test"
import {expect} from "expect"

// .mts because the second body keeps upstream's `.catch((e: any) => e)` annotation verbatim.
export function cases({api,adminHeaders,order,customer,storeHeaders,signInToken,getTransferToken}) {
      it("original customer should be able to decline a transfer request", async () => {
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
          `/store/orders/${order.id}/transfer/decline`,
          { token: await getTransferToken(order.id) },
          {
            headers: {
              ...storeHeaders.headers,
            },
          }
        )

        orderChanges = (
          await api.get(
            `/admin/orders/${order.id}/changes?fields=+declined_at`,
            adminHeaders
          )
        ).data.order_changes

        expect(orderChanges.length).toEqual(1)
        expect(orderChanges[0]).toEqual(
          expect.objectContaining({
            change_type: "transfer",
            status: "declined",
            requested_by: customer.id,
            created_by: customer.id,
            declined_at: expect.any(String),
          })
        )
      })
      it("shound not decline a transfer request without proper token", async () => {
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

        const error = await api
          .post(
            `/store/orders/${order.id}/transfer/decline`,
            { token: "fake-token" },
            {
              headers: {
                ...storeHeaders.headers,
              },
            }
          )
          .catch((e: any) => e)

        expect(error.response.status).toBe(400)
        expect(error.response.data).toEqual(
          expect.objectContaining({
            type: "not_allowed",
            message: "Invalid token.",
          })
        )

        orderChanges = (
          await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
        ).data.order_changes

        expect(orderChanges.length).toEqual(1)
        expect(orderChanges[0]).toEqual(
          expect.objectContaining({
            change_type: "transfer",
            status: "requested",
            declined_at: null,
          })
        )
      })
}
