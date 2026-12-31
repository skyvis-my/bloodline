import {it} from "node:test"
import {expect} from "expect"

// Declarations 522 (jest.spyOn over getWebhookActionAndData) and 737 (in-process
// processPaymentWorkflow) stay unpinned: this harness drives a reference server over HTTP and holds
// no live container. Their ranges and the reason are recorded in the slice handoff.
export function cases({api,adminHeaders,storeHeaders,storeHeadersWithCustomer,appContainer,Modules,PaymentActions,pendingAuthProviderId,webhookProviderPath,waitForPaymentStatus,setTimeout,cart,region,salesChannel,product,shippingOption}) {
      it("should not authorize a payment session that belongs to another order", async () => {
        const completeCartWithPendingSession = async (cartId: string) => {
          const paymentCollection = (
            await api.post(
              "/store/payment-collections",
              { cart_id: cartId },
              storeHeaders
            )
          ).data.payment_collection

          await api.post(
            `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
            { provider_id: pendingAuthProviderId },
            storeHeaders
          )

          return (
            await api.post(`/store/carts/${cartId}/complete`, {}, storeHeaders)
          ).data.order
        }

        const sessionOrder = await completeCartWithPendingSession(cart.id)

        const otherCart = (
          await api.post(
            "/store/carts",
            {
              currency_code: "usd",
              sales_channel_id: salesChannel.id,
              region_id: region.id,
              shipping_address: shippingAddressData,
              items: [{ variant_id: product.variants[0].id, quantity: 1 }],
            },
            storeHeadersWithCustomer
          )
        ).data.cart

        await api.post(
          `/store/carts/${otherCart.id}/shipping-methods`,
          { option_id: shippingOption.id },
          storeHeaders
        )

        const urlOrder = await completeCartWithPendingSession(otherCart.id)

        const orderBefore = (
          await api.get(
            `/admin/orders/${sessionOrder.id}?fields=*payment_collections,*payment_collections.payment_sessions`,
            adminHeaders
          )
        ).data.order

        const sessionId =
          orderBefore.payment_collections[0].payment_sessions[0].id

        const paymentModule = appContainer.resolve(Modules.PAYMENT)
        await paymentModule.updatePaymentSession({
          id: sessionId,
          currency_code: "usd",
          amount: orderBefore.payment_collections[0].amount,
          data: { payment_received: true },
        })

        const response = await api
          .post(
            `/admin/orders/${urlOrder.id}/payment-sessions/authorize`,
            { payment_session_id: sessionId },
            adminHeaders
          )
          .catch((e) => e.response)

        expect(response.status).toBe(400)
        expect(response.data.message).toBe(
          `Payment session ${sessionId} does not belong to order ${urlOrder.id}`
        )

        const orderAfter = (
          await api.get(
            `/admin/orders/${sessionOrder.id}?fields=+payment_status,*payment_collections.payments`,
            adminHeaders
          )
        ).data.order

        expect(orderAfter.payment_status).toBe("awaiting")
        expect(orderAfter.payment_collections[0].payments).toHaveLength(0)
      })
      it("should reject webhooks for an unknown provider", async () => {
        const response = await api
          .post("/hooks/payment/unknown_provider", {})
          .catch((error) => error.response)

        expect(response.status).toBe(400)
      })
      it("should authorize payment via webhook when order exists with pending_authorization", async () => {
        // 1. Complete cart with pending_authorization provider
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

        // 2. Get the session ID and verify initial state
        const orderBefore = (
          await api.get(
            `/admin/orders/${orderId}?fields=+payment_status,*payment_collections,*payment_collections.payment_sessions,*payment_collections.payments`,
            adminHeaders
          )
        ).data.order

        expect(orderBefore.payment_status).toBe("awaiting")
        const sessionId =
          orderBefore.payment_collections[0].payment_sessions[0].id
        expect(orderBefore.payment_collections[0].payments).toHaveLength(0)

        // 3. Update session data so provider returns AUTHORIZED on next authorize call
        const paymentModule = appContainer.resolve(Modules.PAYMENT)
        await paymentModule.updatePaymentSession({
          id: sessionId,
          currency_code: "usd",
          amount: orderBefore.payment_collections[0].amount,
          data: { payment_received: true },
        })

        // 4. Send webhook — the provider's getWebhookActionAndData reads the body
        //    and returns the action. The subscriber + processPaymentWorkflow handle the rest.
        const webhookRes = await api.post(
          `/hooks/payment/${webhookProviderPath}`,
          {
            action: PaymentActions.AUTHORIZED,
            session_id: sessionId,
            amount: orderBefore.payment_collections[0].amount,
          }
        )

        expect(webhookRes.status).toBe(200)

        // 5. Wait for async webhook processing and verify payment is authorized
        await waitForPaymentStatus(orderId, "authorized")

        const orderAfter = (
          await api.get(
            `/admin/orders/${orderId}?fields=+payment_status,*payment_collections,*payment_collections.payments`,
            adminHeaders
          )
        ).data.order

        expect(orderAfter.payment_status).toBe("authorized")
        expect(orderAfter.payment_collections[0].payments).toHaveLength(1)
        expect(orderAfter.payment_collections[0].status).toBe("authorized")
      })
      it("should capture payment via webhook when order exists with pending_authorization and action is SUCCESSFUL", async () => {
        // 1. Complete cart with pending_authorization provider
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

        // 2. Get session ID
        const orderBefore = (
          await api.get(
            `/admin/orders/${orderId}?fields=+payment_status,*payment_collections,*payment_collections.payment_sessions`,
            adminHeaders
          )
        ).data.order

        const sessionId =
          orderBefore.payment_collections[0].payment_sessions[0].id

        // 3. Update session data so provider returns AUTHORIZED
        const paymentModule = appContainer.resolve(Modules.PAYMENT)
        await paymentModule.updatePaymentSession({
          id: sessionId,
          currency_code: "usd",
          amount: orderBefore.payment_collections[0].amount,
          data: { payment_received: true },
        })

        // 4. Send webhook with SUCCESSFUL (autocapture) action
        const webhookRes = await api.post(
          `/hooks/payment/${webhookProviderPath}`,
          {
            action: PaymentActions.SUCCESSFUL,
            session_id: sessionId,
            amount: orderBefore.payment_collections[0].amount,
          }
        )

        expect(webhookRes.status).toBe(200)

        // 5. Wait for async webhook processing and verify payment is captured
        await waitForPaymentStatus(orderId, "captured")

        const orderAfter = (
          await api.get(
            `/admin/orders/${orderId}?fields=+payment_status,*payment_collections,*payment_collections.payments,*payment_collections.payments.captures`,
            adminHeaders
          )
        ).data.order

        expect(orderAfter.payment_status).toBe("captured")
        expect(orderAfter.payment_collections[0].payments).toHaveLength(1)
        expect(
          orderAfter.payment_collections[0].payments[0].captures
        ).toHaveLength(1)
        expect(orderAfter.payment_collections[0].status).toBe("completed")
      })
      it("should NOT complete the cart on an intermediate (PENDING) webhook action when no order exists yet", async () => {
        const paymentCollection = (
          await api.post(
            "/store/payment-collections",
            { cart_id: cart.id },
            storeHeaders
          )
        ).data.payment_collection

        const sessionId = (
          await api.post(
            `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
            { provider_id: pendingAuthProviderId },
            storeHeaders
          )
        ).data.payment_collection.payment_sessions[0].id

        // Make the session authorizable so that, without the action guard,
        // the webhook-driven completion would succeed and complete the cart.
        const paymentModule = appContainer.resolve(Modules.PAYMENT)
        await paymentModule.updatePaymentSession({
          id: sessionId,
          currency_code: "usd",
          amount: paymentCollection.amount,
          data: { payment_received: true },
        })

        const cartBefore = (
          await api.get(`/store/carts/${cart.id}`, storeHeaders)
        ).data.cart
        expect(cartBefore.completed_at).toBeNull()

        const webhookRes = await api.post(
          `/hooks/payment/${webhookProviderPath}`,
          {
            action: PaymentActions.PENDING,
            session_id: sessionId,
            amount: paymentCollection.amount,
          }
        )
        expect(webhookRes.status).toBe(200)

        // The webhook is processed asynchronously. Keep checking for long
        // enough that a (wrongly) triggered completion would have landed —
        // the sibling webhook tests take ~6s for their effects to appear.
        const deadline = Date.now() + 8000
        while (Date.now() < deadline) {
          const cartAfter = (
            await api.get(`/store/carts/${cart.id}`, storeHeaders)
          ).data.cart
          expect(cartAfter.completed_at).toBeNull()
          await setTimeout(500)
        }
      })
}
