import {it} from "node:test"
import {expect} from "expect"

export function cases({api,storeHeaders,adminHeaders,regionWithProvider,regionWithoutProvider,createPaymentCollection}) {
      it("creates a session when the provider is enabled in the cart's region", async () => {
        const { paymentCollection } = await createPaymentCollection(
          regionWithProvider.id
        )

        const { data } = await api.post(
          `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
          { provider_id: "pp_system_default" },
          storeHeaders
        )

        expect(data.payment_collection.payment_sessions).toEqual([
          expect.objectContaining({
            provider_id: "pp_system_default",
            status: "pending",
          }),
        ])
      })
      it("rejects a provider that is not enabled in the cart's region", async () => {
        const { paymentCollection } = await createPaymentCollection(
          regionWithoutProvider.id
        )

        const error = await api
          .post(
            `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
            { provider_id: "pp_system_default" },
            storeHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
        expect(error.response.data.message).toEqual(
          `Payment provider pp_system_default is not enabled in the cart's region ${regionWithoutProvider.id}.`
        )
      })
      it("rejects completing a cart whose session provider was disabled in its region", async () => {
        const { cart, paymentCollection } = await createPaymentCollection(
          regionWithProvider.id
        )

        await api.post(
          `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
          { provider_id: "pp_system_default" },
          storeHeaders
        )

        await api.post(
          `/admin/regions/${regionWithProvider.id}`,
          { payment_providers: [] },
          adminHeaders
        )

        const error = await api
          .post(`/store/carts/${cart.id}/complete`, {}, storeHeaders)
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
        expect(error.response.data.message).toEqual(
          `Payment provider pp_system_default is not enabled in the cart's region ${regionWithProvider.id}.`
        )
      })
}
