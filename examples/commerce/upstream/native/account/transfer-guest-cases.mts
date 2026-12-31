import {it} from "node:test"
import {expect} from "expect"

// Pinned against the Medusa commit in upstream/sources.json.
export function cases({api, adminHeaders, user, createOrderSeeder, container}) {
      it("should transfer an order to a new guest customer, creating it and updating the order email immediately", async () => {
        const { order } = await createOrderSeeder({ api, container })
        const email = "new-guest@medusajs.com"

        await api.post(
          `/admin/orders/${order.id}/transfer/guest`,
          { email },
          adminHeaders
        )

        // A guest customer is created for the email
        const [guest] = (
          await api.get(`/admin/customers?email=${email}`, adminHeaders)
        ).data.customers

        expect(guest).toEqual(
          expect.objectContaining({ email, has_account: false })
        )

        const orderResult = (
          await api.get(
            `/admin/orders/${order.id}?fields=+customer_id,+email`,
            adminHeaders
          )
        ).data.order

        // Applied immediately (no accept step): order now belongs to the new
        // guest and the email is updated to the guest's email
        expect(orderResult.email).toEqual(email)
        expect(orderResult.customer_id).toEqual(guest.id)
        expect(orderResult.customer_id).not.toEqual(order.customer_id)

        const orderChangesResult = (
          await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
        ).data.order_changes

        expect(orderChangesResult.length).toEqual(1)
        expect(orderChangesResult[0]).toEqual(
          expect.objectContaining({
            change_type: "transfer",
            status: "confirmed",
            created_by: user.id,
            confirmed_by: user.id,
            actions: expect.arrayContaining([
              expect.objectContaining({
                action: "TRANSFER_CUSTOMER",
                reference: "customer",
                reference_id: guest.id,
                details: expect.objectContaining({
                  original_email: "tony@stark-industries.com",
                  new_email: email,
                }),
              }),
            ]),
          })
        )
      })
      it("should transfer an order to an existing guest customer", async () => {
        const { order } = await createOrderSeeder({ api, container })

        const existingGuest = (
          await api.post(
            "/admin/customers",
            { first_name: "guest", email: "existing-guest@medusajs.com" },
            adminHeaders
          )
        ).data.customer

        expect(existingGuest.has_account).toBe(false)

        await api.post(
          `/admin/orders/${order.id}/transfer/guest`,
          { email: existingGuest.email },
          adminHeaders
        )

        const orderResult = (
          await api.get(
            `/admin/orders/${order.id}?fields=+customer_id,+email`,
            adminHeaders
          )
        ).data.order

        expect(orderResult.customer_id).toEqual(existingGuest.id)
        expect(orderResult.email).toEqual(existingGuest.email)

        const orderChangesResult = (
          await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
        ).data.order_changes

        expect(orderChangesResult.length).toEqual(1)
        expect(orderChangesResult[0]).toEqual(
          expect.objectContaining({
            change_type: "transfer",
            status: "confirmed",
            created_by: user.id,
            confirmed_by: user.id,
            actions: expect.arrayContaining([
              expect.objectContaining({
                action: "TRANSFER_CUSTOMER",
                reference: "customer",
                reference_id: existingGuest.id,
                details: expect.objectContaining({
                  original_email: "tony@stark-industries.com",
                  new_email: existingGuest.email,
                }),
              }),
            ]),
          })
        )
      })
      it("should fail to transfer an order to the customer it already belongs to", async () => {
        const { order } = await createOrderSeeder({ api, container })

        const currentOrder = (
          await api.get(
            `/admin/orders/${order.id}?fields=+customer_id,+email`,
            adminHeaders
          )
        ).data.order

        const err = await api
          .post(
            `/admin/orders/${order.id}/transfer/guest`,
            { email: currentOrder.email },
            adminHeaders
          )
          .catch((e: any) => e)

        expect(err.response.status).toBe(400)
        expect(err.response.data).toEqual(
          expect.objectContaining({
            type: "invalid_data",
            message: `Order: ${order.id} already belongs to customer: ${currentOrder.customer_id}`,
          })
        )
      })
      it("should fail to transfer an order with an invalid email", async () => {
        const { order } = await createOrderSeeder({ api, container })

        const err = await api
          .post(
            `/admin/orders/${order.id}/transfer/guest`,
            { email: "not-an-email" },
            adminHeaders
          )
          .catch((e: any) => e)

        expect(err.response.status).toBe(400)
      })
}
