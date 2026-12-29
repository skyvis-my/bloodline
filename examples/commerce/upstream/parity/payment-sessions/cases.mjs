import {it} from "node:test"
import {expect} from "expect"

// The original describe keeps its cart handle at the group level and the guest case assigns it
// there, so the ported bodies sit over the same declaration.
export function cases({api,adminHeaders,storeHeaders,storeHeadersWithCustomer,region,salesChannel,product,order}) {
        let cart
      it("should create a session when the customer is a guest", async () => {
        cart = (
          await api.post(
            "/store/carts",
            {
              region_id: region.id,
              items: [{ variant_id: product.variants[0].id, quantity: 1 }],
              sales_channel_id: salesChannel.id,
            },
            storeHeaders
          )
        ).data.cart

        const paymentCollection = (
          await api.post(
            `/store/payment-collections`,
            {
              cart_id: cart.id,
            },
            storeHeaders
          )
        ).data.payment_collection

        await api.post(
          `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
          { provider_id: "pp_system_default" },
          storeHeaders
        )

        // Adding a second payment session to ensure only one session gets created
        const {
          data: { payment_collection },
        } = await api.post(
          `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
          { provider_id: "pp_system_default" },
          storeHeaders
        )

        expect(payment_collection.payment_sessions).toEqual([
          expect.objectContaining({
            currency_code: "usd",
            provider_id: "pp_system_default",
            status: "pending",
            amount: 150,
          }),
        ])
      })
      it("should create a session when the customer is authenticated", async () => {
        cart = (
          await api.post(
            "/store/carts",
            {
              region_id: region.id,
              items: [{ variant_id: product.variants[0].id, quantity: 1 }],
              sales_channel_id: salesChannel.id,
            },
            storeHeadersWithCustomer
          )
        ).data.cart

        const paymentCollection = (
          await api.post(
            `/store/payment-collections`,
            { cart_id: cart.id },
            storeHeadersWithCustomer
          )
        ).data.payment_collection

        const {
          data: { payment_collection },
        } = await api.post(
          `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
          { provider_id: "pp_system_default" },
          storeHeadersWithCustomer
        )

        // TODO: This does not create an account holder as the system payment provider does not support it
        // Create a custom system payment provider that supports it or add account holder support to the system payment provider
        // This test will pass through the account holder creation step though, which is what the test is checking for
        expect(payment_collection.payment_sessions).toEqual([
          expect.objectContaining({
            currency_code: "usd",
            provider_id: "pp_system_default",
            status: "pending",
            amount: 150,
          }),
        ])
      })
      it("should return 404 when the payment collection does not exist", async () => {
        const error = await api
          .post(
            `/store/payment-collections/pay_col_does_not_exist/payment-sessions`,
            { provider_id: "pp_system_default" },
            storeHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(404)
        expect(error.response.data).toEqual({
          type: "not_found",
          message: "PaymentCollection id not found: pay_col_does_not_exist",
        })
      })
      it("should create a payment session via the admin endpoint", async () => {
        const paymentCollection = (
          await api.post(
            "/admin/payment-collections",
            { order_id: order.id, amount: 100 },
            adminHeaders
          )
        ).data.payment_collection

        const {
          data: { payment_collection },
        } = await api.post(
          `/admin/payment-collections/${paymentCollection.id}/payment-sessions`,
          { provider_id: "pp_system_default" },
          adminHeaders
        )

        expect(payment_collection.payment_sessions).toEqual([
          expect.objectContaining({
            provider_id: "pp_system_default",
            status: "pending",
            amount: 100,
          }),
        ])
      })
      it("should return 404 when the payment collection does not exist", async () => {
        const error = await api
          .post(
            `/admin/payment-collections/pay_col_does_not_exist/payment-sessions`,
            { provider_id: "pp_system_default" },
            adminHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(404)
        expect(error.response.data).toEqual({
          type: "not_found",
          message: "PaymentCollection id not found: pay_col_does_not_exist",
        })
      })
}
