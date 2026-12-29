import {it,beforeEach} from "node:test"
import {expect} from "expect"

export function cases({api,storeHeaders,adminHeaders,Modules,getContainer,createCart,regionWithProvider}) {
  const appContainer=getContainer()
  const pendingAuthProviderId="pp_pending-auth_pending-auth"
  let cart
  beforeEach(async()=>{ cart=await createCart(regionWithProvider.id,true) })
      it("should create an order when payment returns pending_authorization", async () => {
        const paymentCollection = (
          await api.post(
            "/store/payment-collections",
            { cart_id: cart.id },
            storeHeaders
          )
        ).data.payment_collection

        await api.post(
          `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
          { provider_id: pendingAuthProviderId },
          storeHeaders
        )

        const completedCart = (
          await api.post(`/store/carts/${cart.id}/complete`, {}, storeHeaders)
        ).data

        // Order should be created despite pending payment
        expect(completedCart.type).toBe("order")
        expect(completedCart.order).toEqual(
          expect.objectContaining({
            id: expect.any(String),
            currency_code: "usd",
            status: "pending",
          })
        )

        const orderId = completedCart.order.id

        // Verify order payment status is "awaiting"
        const order = (
          await api.get(
            `/admin/orders/${orderId}?fields=+payment_status,*payment_collections,*payment_collections.payment_sessions,*payment_collections.payments`,
            adminHeaders
          )
        ).data.order

        expect(order.payment_status).toBe("awaiting")

        // Verify no payment record exists
        const payments = order.payment_collections?.[0]?.payments ?? []
        expect(payments).toHaveLength(0)

        // Verify payment session is in pending_authorization
        const sessions = order.payment_collections?.[0]?.payment_sessions ?? []
        expect(sessions).toHaveLength(1)
        expect(sessions[0].status).toBe("pending_authorization")
      })
      it("should return the same order on idempotent retry", async () => {
        const paymentCollection = (
          await api.post(
            "/store/payment-collections",
            { cart_id: cart.id },
            storeHeaders
          )
        ).data.payment_collection

        await api.post(
          `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
          { provider_id: pendingAuthProviderId },
          storeHeaders
        )

        const firstComplete = (
          await api.post(`/store/carts/${cart.id}/complete`, {}, storeHeaders)
        ).data

        expect(firstComplete.type).toBe("order")

        // Second completion should return same order
        const secondComplete = (
          await api.post(`/store/carts/${cart.id}/complete`, {}, storeHeaders)
        ).data

        expect(secondComplete.type).toBe("order")
        expect(secondComplete.order.id).toBe(firstComplete.order.id)
      })
      it("should authorize a pending payment session when provider confirms payment", async () => {
        // Complete cart with pending_authorization
        const paymentCollection = (
          await api.post(
            "/store/payment-collections",
            { cart_id: cart.id },
            storeHeaders
          )
        ).data.payment_collection

        await api.post(
          `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
          { provider_id: pendingAuthProviderId },
          storeHeaders
        )

        const completedCart = (
          await api.post(`/store/carts/${cart.id}/complete`, {}, storeHeaders)
        ).data

        expect(completedCart.type).toBe("order")
        const orderId = completedCart.order.id

        // Get the payment session ID
        const orderBefore = (
          await api.get(
            `/admin/orders/${orderId}?fields=*payment_collections,*payment_collections.payment_sessions`,
            adminHeaders
          )
        ).data.order

        const sessionId =
          orderBefore.payment_collections[0].payment_sessions[0].id

        // Simulate payment arriving by updating session data
        const paymentModule = appContainer.resolve(Modules.PAYMENT)
        await paymentModule.updatePaymentSession({
          id: sessionId,
          currency_code: "usd",
          amount: orderBefore.payment_collections[0].amount,
          data: { payment_received: true },
        })

        // Admin triggers authorization
        const authResult = (
          await api.post(
            `/admin/orders/${orderId}/payment-sessions/authorize?fields=+payment_status`,
            { payment_session_id: sessionId },
            adminHeaders
          )
        ).data

        expect(authResult.is_authorized).toBe(true)
        expect(authResult.order).toEqual(
          expect.objectContaining({
            id: orderId,
            payment_status: "authorized",
          })
        )

        // Verify order now has authorized payment status
        const orderAfter = (
          await api.get(
            `/admin/orders/${orderId}?fields=+payment_status,*payment_collections.payments`,
            adminHeaders
          )
        ).data.order

        expect(orderAfter.payment_status).toBe("authorized")
        expect(orderAfter.payment_collections[0].payments).toHaveLength(1)
      })
      it("should return still-pending status when provider has not received payment", async () => {
        const paymentCollection = (
          await api.post(
            "/store/payment-collections",
            { cart_id: cart.id },
            storeHeaders
          )
        ).data.payment_collection

        await api.post(
          `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
          { provider_id: pendingAuthProviderId },
          storeHeaders
        )

        const completedCart = (
          await api.post(`/store/carts/${cart.id}/complete`, {}, storeHeaders)
        ).data

        expect(completedCart.type).toBe("order")
        const orderId = completedCart.order.id

        // Get session and collection IDs
        const order = (
          await api.get(
            `/admin/orders/${orderId}?fields=*payment_collections,*payment_collections.payment_sessions`,
            adminHeaders
          )
        ).data.order

        const sessionId = order.payment_collections[0].payment_sessions[0].id

        // Admin triggers authorization — payment NOT received yet
        // The provider will return pending_authorization again
        const authResult = (
          await api.post(
            `/admin/orders/${orderId}/payment-sessions/authorize?fields=+payment_status`,
            { payment_session_id: sessionId },
            adminHeaders
          )
        ).data

        // Order should still be awaiting
        expect(authResult.is_authorized).toBe(false)
        expect(authResult.order).toEqual(
          expect.objectContaining({
            id: orderId,
            payment_status: "awaiting",
          })
        )

        // Order should still be awaiting
        const orderAfter = (
          await api.get(
            `/admin/orders/${orderId}?fields=+payment_status`,
            adminHeaders
          )
        ).data.order

        expect(orderAfter.payment_status).toBe("awaiting")
      })
}
