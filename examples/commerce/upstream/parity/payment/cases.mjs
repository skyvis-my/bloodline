import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,order,adminUser,createClaim}) {
      it("should capture an authorized payment", async () => {
        const payment = order.payment_collections[0].payments[0]

        const response = await api.post(
          `/admin/payments/${payment.id}/capture?fields=+captures.created_by`,
          undefined,
          adminHeaders
        )

        expect(response.data.payment).toEqual(
          expect.objectContaining({
            id: payment.id,
            captured_at: expect.any(String),
            captures: [
              expect.objectContaining({
                id: expect.any(String),
                amount: 100,
                created_by: adminUser.id,
              }),
            ],
            refunds: [],
            amount: 100,
          })
        )
        expect(response.status).toEqual(200)
      })
      it("should throw if capture amount is greater than authorized amount", async () => {
        const payment = order.payment_collections[0].payments[0]

        const response = await api.post(
          `/admin/payments/${payment.id}/capture`,
          { amount: 75 },
          adminHeaders
        )

        expect(response.data.payment).toEqual(
          expect.objectContaining({
            id: payment.id,
            captured_at: null, // not fully captured yet
            captures: [
              expect.objectContaining({
                id: expect.any(String),
                amount: 75,
              }),
            ],
            refunds: [],
            amount: 100,
          })
        )
        expect(response.status).toEqual(200)

        const errResponse = await api
          .post(
            `/admin/payments/${payment.id}/capture`,
            { amount: 75 },
            adminHeaders
          )
          .catch((e) => e)

        expect(errResponse.response.data.message).toEqual(
          "You cannot capture more than the authorized amount substracted by what is already captured."
        )
      })
      it("should return payment if payment is already fully captured", async () => {
        const payment = order.payment_collections[0].payments[0]

        const response = await api.post(
          `/admin/payments/${payment.id}/capture`,
          undefined,
          adminHeaders
        )

        expect(response.data.payment).toEqual(
          expect.objectContaining({
            id: payment.id,
            captured_at: expect.any(String),
            captures: [
              expect.objectContaining({
                id: expect.any(String),
                amount: 100,
              }),
            ],
            refunds: [],
            amount: 100,
          })
        )
        expect(response.status).toEqual(200)

        const anotherResponse = await api.post(
          `/admin/payments/${payment.id}/capture`,
          undefined,
          adminHeaders
        )

        expect(anotherResponse.data.payment).toEqual(
          expect.objectContaining({
            id: payment.id,
            captured_at: expect.any(String),
            captures: [
              expect.objectContaining({
                id: expect.any(String),
                amount: 100,
              }),
            ],
            refunds: [],
            amount: 100,
          })
        )
        expect(anotherResponse.status).toEqual(200)
      })
      it("should refund a captured payment", async () => {
        const payment = order.payment_collections[0].payments[0]

        await api.post(
          `/admin/payments/${payment.id}/capture`,
          undefined,
          adminHeaders
        )

        await createClaim({ order })

        const refundReason = (
          await api.post(
            `/admin/refund-reasons`,
            { label: "test", code: "test" },
            adminHeaders
          )
        ).data.refund_reason

        // BREAKING: reason is now refund_reason_id
        const response = await api.post(
          `/admin/payments/${payment.id}/refund`,
          {
            amount: 50,
            refund_reason_id: refundReason.id,
            note: "Do not like it",
          },
          adminHeaders
        )

        // BREAKING: Response was `data.refund` in V1 with payment ID, reason, and amount
        expect(response.status).toEqual(200)
        expect(response.data.payment).toEqual(
          expect.objectContaining({
            id: payment.id,
            captured_at: expect.any(String),
            captures: [
              expect.objectContaining({
                id: expect.any(String),
                amount: 100,
              }),
            ],
            refunds: [
              expect.objectContaining({
                id: expect.any(String),
                amount: 50,
                note: "Do not like it",
                refund_reason_id: refundReason.id,
                refund_reason: expect.objectContaining({
                  label: "test",
                  code: "test",
                }),
              }),
            ],
            amount: 100,
          })
        )
      })
      it("should not duplicate the order bookkeeping when a refund is replayed", async () => {
        const payment = order.payment_collections[0].payments[0]

        const refundReason = (
          await api.post(
            `/admin/refund-reasons`,
            { label: "Test", code: "test" },
            adminHeaders
          )
        ).data.refund_reason

        await api.post(
          `/admin/payments/${payment.id}/capture`,
          undefined,
          adminHeaders
        )

        const body = {
          amount: 50,
          refund_reason_id: refundReason.id,
          idempotency_key: "rma_42_refund",
        }

        await api.post(
          `/admin/payments/${payment.id}/refund`,
          body,
          adminHeaders
        )

        const afterFirst = (
          await api.get(`/admin/orders/${order.id}`, adminHeaders)
        ).data.order

        await api.post(
          `/admin/payments/${payment.id}/refund`,
          body,
          adminHeaders
        )

        const afterReplay = (
          await api.get(`/admin/orders/${order.id}`, adminHeaders)
        ).data.order

        // A replay moves no funds, so it must not add a credit line or shift
        // what the order says is still owed.
        expect(afterReplay.credit_lines).toHaveLength(
          afterFirst.credit_lines.length
        )
        expect(afterReplay.credit_line_total).toEqual(
          afterFirst.credit_line_total
        )
        expect(afterReplay.summary.pending_difference).toEqual(
          afterFirst.summary.pending_difference
        )
      })
      it("should reject a replayed idempotency key used for a different amount", async () => {
        const payment = order.payment_collections[0].payments[0]

        await api.post(
          `/admin/payments/${payment.id}/capture`,
          undefined,
          adminHeaders
        )

        await api.post(
          `/admin/payments/${payment.id}/refund`,
          { amount: 50, idempotency_key: "rma_42_refund" },
          adminHeaders
        )

        const error = await api
          .post(
            `/admin/payments/${payment.id}/refund`,
            { amount: 25, idempotency_key: "rma_42_refund" },
            adminHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
      })
      it("should reject an empty idempotency key", async () => {
        const payment = order.payment_collections[0].payments[0]

        const error = await api
          .post(
            `/admin/payments/${payment.id}/refund`,
            { amount: 50, idempotency_key: "" },
            adminHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
      })
      it("should reject a refund with an amount of 0", async () => {
        const payment = order.payment_collections[0].payments[0]

        await api.post(
          `/admin/payments/${payment.id}/capture`,
          undefined,
          adminHeaders
        )

        const error = await api
          .post(
            `/admin/payments/${payment.id}/refund`,
            { amount: 0 },
            adminHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
      })
      it("should reject a refund with a negative amount", async () => {
        const payment = order.payment_collections[0].payments[0]

        await api.post(
          `/admin/payments/${payment.id}/capture`,
          undefined,
          adminHeaders
        )

        const error = await api
          .post(
            `/admin/payments/${payment.id}/refund`,
            { amount: -50 },
            adminHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
      })
      it("should issue multiple refunds", async () => {
        const payment = order.payment_collections[0].payments[0]

        await api.post(
          `/admin/payments/${payment.id}/capture`,
          undefined,
          adminHeaders
        )

        const refundReason = (
          await api.post(
            `/admin/refund-reasons`,
            { label: "test", code: "test" },
            adminHeaders
          )
        ).data.refund_reason

        await createClaim({ order })

        await api.post(
          `/admin/payments/${payment.id}/refund`,
          {
            amount: 25,
            refund_reason_id: refundReason.id,
            note: "Do not like it",
          },
          adminHeaders
        )

        await api.post(
          `/admin/payments/${payment.id}/refund`,
          {
            amount: 25,
            refund_reason_id: refundReason.id,
            note: "Do not like it",
          },
          adminHeaders
        )

        const refundedPayment = (
          await api.get(`/admin/payments/${payment.id}`, adminHeaders)
        ).data.payment

        expect(refundedPayment).toEqual(
          expect.objectContaining({
            id: payment.id,
            currency_code: "usd",
            amount: 100,
            captured_at: expect.any(String),
            captures: [
              expect.objectContaining({
                amount: 100,
              }),
            ],
            refunds: [
              expect.objectContaining({
                amount: 25,
                note: "Do not like it",
              }),
              expect.objectContaining({
                amount: 25,
                note: "Do not like it",
              }),
            ],
          })
        )
      })
      it("should create credit lines if issuing a refund when outstanding amount if >= 0", async () => {
        const payment = order.payment_collections[0].payments[0]

        const refundReason = (
          await api.post(
            `/admin/refund-reasons`,
            { label: "Test", code: "test" },
            adminHeaders
          )
        ).data.refund_reason

        await api.post(
          `/admin/payments/${payment.id}/capture`,
          undefined,
          adminHeaders
        )

        await api.post(
          `/admin/payments/${payment.id}/refund`,
          {
            amount: 50,
            refund_reason_id: refundReason.id,
          },
          adminHeaders
        )

        const updatedOrder = (
          await api.get(`/admin/orders/${order.id}`, adminHeaders)
        ).data.order

        expect(updatedOrder.credit_line_total).toEqual(50)
        expect(updatedOrder.credit_lines).toEqual([
          expect.objectContaining({
            reference: "Test",
            reference_id: "test",
          }),
        ])
      })
      it("should refund the payment and create a credit line once the order change is cancelled", async () => {
        const payment = order.payment_collections[0].payments[0]

        await api.post(
          `/admin/payments/${payment.id}/capture`,
          undefined,
          adminHeaders
        )

        await api.post(
          "/admin/order-edits",
          { order_id: order.id, description: "Pending edit" },
          adminHeaders
        )
        await api.delete(`/admin/order-edits/${order.id}`, adminHeaders)

        const response = await api.post(
          `/admin/payments/${payment.id}/refund`,
          { amount: 50 },
          adminHeaders
        )

        expect(response.status).toEqual(200)

        const updatedOrder = (
          await api.get(`/admin/orders/${order.id}`, adminHeaders)
        ).data.order
        expect(updatedOrder.credit_line_total).toEqual(50)
        expect(updatedOrder.credit_lines).toHaveLength(1)
      })
      it("should throw if the refund amount exceeds the payment amount", async () => {
        const payment = order.payment_collections[0].payments[0]

        const refundReason = (
          await api.post(
            `/admin/refund-reasons`,
            { label: "Test", code: "test" },
            adminHeaders
          )
        ).data.refund_reason

        await api.post(
          `/admin/payments/${payment.id}/capture`,
          undefined,
          adminHeaders
        )

        await api.post(
          `/admin/payments/${payment.id}/refund`,
          {
            amount: 50,
            refund_reason_id: refundReason.id,
          },
          adminHeaders
        )

        const updatedOrder = (
          await api.get(`/admin/orders/${order.id}`, adminHeaders)
        ).data.order

        expect(updatedOrder.credit_line_total).toEqual(50)
        expect(updatedOrder.credit_lines).toEqual([
          expect.objectContaining({
            reference: "Test",
            reference_id: "test",
          }),
        ])

        try {
          await api.post(
            `/admin/payments/${payment.id}/refund`,
            {
              amount: 5000,
              refund_reason_id: refundReason.id,
            },
            adminHeaders
          )
        } catch (error) {
          expect(error.response.status).toBe(400)
          expect(error.response.data.message).toBe(
            "You are not allowed to refund more than the captured amount"
          )
        }

        const updatedUpdatedOrder = (
          await api.get(`/admin/orders/${order.id}`, adminHeaders)
        ).data.order

        expect(updatedUpdatedOrder.credit_line_total).toEqual(50)
        expect(updatedUpdatedOrder.credit_lines).toEqual([
          expect.objectContaining({
            reference: "Test",
            reference_id: "test",
          }),
        ])
      })
      it("should allow refund slightly exceeding captured amount within currency epsilon", async () => {
        const payment = order.payment_collections[0].payments[0]

        const refundReason = (
          await api.post(
            `/admin/refund-reasons`,
            { label: "test", code: "test" },
            adminHeaders
          )
        ).data.refund_reason

        // Capture with sub-cent precision amount (more decimals than USD supports)
        await api.post(
          `/admin/payments/${payment.id}/capture`,
          { amount: 87.957975 },
          adminHeaders
        )

        // 87.96 > 87.957975 but the difference (0.002025) is within USD epsilon (0.01)
        const response = await api.post(
          `/admin/payments/${payment.id}/refund`,
          {
            amount: 87.96,
            refund_reason_id: refundReason.id,
          },
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.payment).toEqual(
          expect.objectContaining({
            id: payment.id,
            refunds: [
              expect.objectContaining({
                amount: 87.96,
              }),
            ],
          })
        )
      })
}
