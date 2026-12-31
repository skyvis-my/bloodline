import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,order,customer,storeHeaders,user,signInToken,getTransferToken}) {
      it("should fail to accept order transfer with invalid token", async () => {
        await api.post(
          `/admin/orders/${order.id}/transfer`,
          {
            customer_id: customer.id,
          },
          adminHeaders
        )

        const orderChangesResult = (
          await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
        ).data.order_changes

        expect(orderChangesResult.length).toEqual(1)
        expect(orderChangesResult[0]).toEqual(
          expect.objectContaining({
            change_type: "transfer",
            status: "requested",
            requested_by: user.id,
            created_by: user.id,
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

        const err = await api
          .post(
            `/store/orders/${order.id}/transfer/accept`,
            { token: "fake-token" },
            {
              headers: {
                ...storeHeaders.headers,
              },
            }
          )
          .catch((e: any) => e)

        expect(err.response.status).toBe(400)
        expect(err.response.data).toEqual(
          expect.objectContaining({
            type: "not_allowed",
            message: `Invalid token.`,
          })
        )
      })
      it("should pass order transfer flow from storefront successfully", async () => {
        // 1. Customer requests order transfer
        const storeOrder = (
          await api.post(
            `/store/orders/${order.id}/transfer/request?fields=+email,+customer_id`,
            {},
            {
              headers: {
                authorization: `Bearer ${signInToken}`,
                ...storeHeaders.headers,
              },
            }
          )
        ).data.order

        // 2. Order still belongs to the guest customer since the transfer hasn't been accepted yet
        expect(storeOrder.email).toEqual("tony@stark-industries.com")
        expect(storeOrder.customer_id).not.toEqual(customer.id)

        const orderChanges = (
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
                details: {
                  original_email: "tony@stark-industries.com",
                },
              }),
            ]),
          })
        )

        // 3. Guest customer who received the token accepts the transfer
        const finalOrder = (
          await api.post(
            `/store/orders/${order.id}/transfer/accept?fields=+email,+customer_id`,
            { token: await getTransferToken(order.id) },
            storeHeaders
          )
        ).data.order

        // 4. Customer account is now associated with the order and email is still the original email, since update_order_email is not true on the request
        expect(finalOrder.email).toEqual("tony@stark-industries.com")
        expect(finalOrder.customer_id).toEqual(customer.id)
      })
}
