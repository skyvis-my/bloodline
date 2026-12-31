import {it} from "node:test"
import {expect} from "expect"
import {randomUUID} from "node:crypto"

const ApiKeyType = {SECRET: "secret", PUBLIC: "public"}

// Slice draft-admin: the create / edit / add-shipping / confirm / convert lifecycle that the
// parity suites under ../../parity/draft-order and native/orders/draft-orders-cases.mjs leave
// unpinned. Byte-exact from integration-tests/http/__tests__/draft-order/admin/draft-order.spec.ts
// at Medusa v2.25.6 (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9):
//   256-297    should use the secret key linked user to set created_by
//   472-560    should recompute tax lines when the shipping address changes and carry the
//              current jurisdiction's tax into the converted order
//   562-637    should create reservations on draft order to order conversion
//   1956-2100  should ensure that the shipping method is removed from the order and tax lines
//              are updated with multiple shipping methods
//   2489-2530  should convert a draft order with an out-of-stock item added with allow_backorder
//
// Market only: directories()[0] in ./lifecycle.test.mjs is the Axios client at MARKET_BASE with
// the demo admin bearer. Upstream seeds the jurisdiction ladder with the tax module container
// (integration-tests/modules/__tests__/fixtures/tax/index.ts); this runner files the same rates
// through Admin HTTP instead, and every body stays as upstream wrote it.
export function cases({api, adminHeaders, region, salesChannel, testDraftOrder, product,
                       inventoryItemLarge, inventoryItemMedium, shippingOption,
                       shippingOptionHeavy, edit, userId, apiKey}) {
      it("should use the secret key linked user to set created_by", async () => {
        apiKey = (
          await api.post(
            "/admin/api-keys",
            {
              title: "secret-key",
              type: ApiKeyType.SECRET,
            },
            adminHeaders
          )
        ).data.api_key

        const draftOrderResponse = await api.post(
          `/admin/draft-orders/${testDraftOrder.id}`,
          {
            email: "test_new@test.com",
          },
          {
            headers: {
              Authorization: `Basic ${apiKey.token}`,
            },
          }
        )

        expect(draftOrderResponse.status).toBe(200)
        expect(draftOrderResponse.data.draft_order.email).toBe(
          "test_new@test.com"
        )

        const orderChange = (
          await api.get(
            `/admin/orders/${testDraftOrder.id}/changes`,
            adminHeaders
          )
        ).data.order_changes[0]

        expect(orderChange).toEqual(
          expect.objectContaining({
            created_by: userId,
          })
        )
      })
      it("should recompute tax lines when the shipping address changes and carry the current jurisdiction's tax into the converted order", async () => {
        // Add an item under the US default jurisdiction (2%)
        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit`,
          {},
          adminHeaders
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
          {
            items: [
              {
                variant_id: product.variants.find((v) => v.title === "L shirt")
                  .id,
                quantity: 1,
              },
            ],
          },
          adminHeaders
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
          {},
          adminHeaders
        )

        const taxFields =
          "?fields=+tax_total,+items.tax_total,+items.tax_lines.rate"

        let draftOrder = (
          await api.get(
            `/admin/draft-orders/${testDraftOrder.id}${taxFields}`,
            adminHeaders
          )
        ).data.draft_order

        expect(draftOrder.items[0].tax_lines).toEqual([
          expect.objectContaining({ rate: 2 }),
        ])
        expect(draftOrder.items[0].tax_total).toBe(0.2)

        // Change the shipping address to the CA province jurisdiction (5%)
        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}`,
          {
            shipping_address: {
              province: "CA",
            },
          },
          adminHeaders
        )

        // Tax lines should be recomputed to reflect the new jurisdiction
        draftOrder = (
          await api.get(
            `/admin/draft-orders/${testDraftOrder.id}${taxFields}`,
            adminHeaders
          )
        ).data.draft_order

        expect(draftOrder.items[0].tax_lines).toEqual([
          expect.objectContaining({ rate: 5 }),
        ])
        expect(draftOrder.items[0].tax_total).toBe(0.5)

        // Convert to order and confirm the placed order reflects the current jurisdiction
        const response = await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/convert-to-order`,
          {},
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.order.status).toBe("pending")

        const order = (
          await api.get(
            `/admin/orders/${response.data.order.id}${taxFields}`,
            adminHeaders
          )
        ).data.order

        expect(order.items[0].tax_lines).toEqual([
          expect.objectContaining({ rate: 5 }),
        ])
        expect(order.items[0].tax_total).toBe(0.5)
      })
      it("should create reservations on draft order to order conversion", async () => {
        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit`,
          {},
          adminHeaders
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
          {
            items: [
              {
                variant_id: product.variants.find((v) => v.title === "L shirt")
                  .id,
                quantity: 1,
              },
            ],
          },
          adminHeaders
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
          {
            items: [
              {
                variant_id: product.variants.find((v) => v.title === "M shirt")
                  .id,
                quantity: 1,
              },
            ],
          },
          adminHeaders
        )

        let reservations = (await api.get(`/admin/reservations`, adminHeaders))
          .data.reservations

        expect(reservations.length).toBe(0)

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
          {},
          adminHeaders
        )

        reservations = (await api.get(`/admin/reservations`, adminHeaders)).data
          .reservations

        expect(reservations.length).toBe(0)

        const response = await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/convert-to-order`,
          {},
          adminHeaders
        )

        reservations = (await api.get(`/admin/reservations`, adminHeaders)).data
          .reservations

        expect(reservations).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              inventory_item_id: inventoryItemLarge.id,
              quantity: 1,
            }),
            expect.objectContaining({
              inventory_item_id: inventoryItemMedium.id,
              quantity: 1,
            }),
          ])
        )

        expect(response.status).toBe(200)
        expect(response.data.order.status).toBe("pending")
      })
      it("should ensure that the shipping method is removed from the order and tax lines are updated with multiple shipping methods", async () => {
        /**
         * Add Heavy SO
         */

        edit = (
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            {},
            adminHeaders
          )
        ).data.draft_order_preview

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/shipping-methods`,
          {
            shipping_option_id: shippingOptionHeavy.id,
          },
          adminHeaders
        )

        edit = (
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )
        ).data.draft_order_preview

        /**
         * Tax rate -> 2%
         *
         * One product -> 10$
         * Shipping method 1 -> 5$
         * Shipping method 2 -> 10$
         */

        expect(edit).toEqual(
          expect.objectContaining({
            total: 25.5,
            subtotal: 25,
            tax_total: 0.5,

            items: [
              expect.objectContaining({
                subtotal: 10,
                total: 10.2,
                tax_total: 0.2,
                tax_lines: [
                  expect.objectContaining({
                    rate: 2,
                  }),
                ],
              }),
            ],
            shipping_methods: expect.arrayContaining([
              expect.objectContaining({
                shipping_option_id: shippingOption.id,
                amount: 5,
                subtotal: 5,
                total: 5.1,
                tax_total: 0.1,
              }),
              expect.objectContaining({
                shipping_option_id: shippingOptionHeavy.id,
                amount: 10,
                subtotal: 10,
                total: 10.2,
                tax_total: 0.2,
              }),
            ]),
          })
        )

        /**
         * Remove Heavy shipping method
         */

        edit = (
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            {},
            adminHeaders
          )
        ).data.draft_order_preview

        const response = await api.delete(
          `/admin/draft-orders/${
            testDraftOrder.id
          }/edit/shipping-methods/method/${
            edit.shipping_methods.find(
              (sm) => sm.shipping_option_id === shippingOptionHeavy.id
            ).id
          }`,
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.draft_order_preview.shipping_methods.length).toBe(
          1
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
          {},
          adminHeaders
        )

        const order = (
          await api.get(
            `/admin/draft-orders/${testDraftOrder.id}?fields=+total,+subtotal,+tax_total,+items.subtotal,+items.total,+items.tax_total,+shipping_methods.amount,+shipping_methods.subtotal,+shipping_methods.total,+shipping_methods.tax_total`,
            adminHeaders
          )
        ).data.draft_order

        expect(order).toEqual(
          expect.objectContaining({
            total: 15.3,
            subtotal: 15,
            tax_total: 0.3,

            items: [
              expect.objectContaining({
                subtotal: 10,
                total: 10.2,
                tax_total: 0.2,
                tax_lines: [
                  expect.objectContaining({
                    rate: 2,
                  }),
                ],
              }),
            ],
            shipping_methods: expect.arrayContaining([
              expect.objectContaining({
                shipping_option_id: shippingOption.id,
                amount: 5,
                subtotal: 5,
                total: 5.1,
                tax_total: 0.1,
              }),
            ]),
          })
        )
      })
      it("should convert a draft order with an out-of-stock item added with allow_backorder", async () => {
        const variantId = outOfStockProduct.variants[0].id

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
          {
            items: [
              { variant_id: variantId, quantity: 2, allow_backorder: true },
            ],
          },
          adminHeaders
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
          {},
          adminHeaders
        )

        const response = await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/convert-to-order`,
          {},
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.order.status).toBe("pending")

        const reservations = (
          await api.get(
            `/admin/reservations?inventory_item_id[]=${outOfStockInventoryItem.id}`,
            adminHeaders
          )
        ).data.reservations

        expect(reservations).toEqual([
          expect.objectContaining({
            inventory_item_id: outOfStockInventoryItem.id,
            quantity: 2,
          }),
        ])
      })
}
