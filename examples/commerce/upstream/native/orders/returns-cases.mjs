import {it} from "node:test"
import {expect} from "expect"
import {directories} from "../../currency/currency-fixture.mjs"
import {checkoutOrder} from "./orders-seed.mjs"

// Market-only port of the after-sales returns suites, pinned to Medusa v2.25.6
// (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9) from
// integration-tests/http/__tests__/returns/returns.spec.ts.
//
// Ported bodies, in source order (the first is a plain indented it(" so the file opens on it):
//   436-856    should initiate a return
//   1235-1269  should confirm return request
//   1449-1476  gets a return reason
//   1477-1495  updates a return reason
//   1496-1508  deletes a return reason
//   1513-1574  should request a return (Store Returns lifecycle)
//
// Skipped, with the wave-contract category that blocks each one:
//   338-435    Full flow with 2 orders -- not a requested target; it seeds a second
//              module-fabricated order2 and asserts only a list length, adding no assertion
//              Market can hold while doubling the RMA fixture.
//   858-949    should cancel a return request -- the body calls getContainer().resolve(
//              Modules.ORDER).listOrderShippingMethods, a module service no HTTP route reproduces.
//   951-1083   should receive the return -- reads a returnId created by a describe-scoped
//              beforeEach on the module order; the receive legs are Market draft transitions that
//              do not reproduce the upstream receipt/fulfillment shape.
//   1084-1143  should receive the return in multiple batches -- same beforeEach returnId plus the
//              draft receive/confirm machine.
//   1144-1233  it.each receive table -- an indented it.each("...") table cannot open the file (the
//              scan looks for a plain it(" and the checker forbids a table as the first block), and
//              it is beforeEach-scoped to the receive set.
//   1271-1349  should confirm return request with shipping -- beforeEach returnId plus the draft
//              shipping/receive legs.
//   1350-1385  should confirm return request (second describe) -- a second beforeEach returnId.
//   1386-1447  should confirm return request with shipping (second describe) -- same.
//
// Where Market semantics may diverge from Medusa (flag for the lead to triage):
//   - Return reasons: Market files a reason under exactly {value, label, description}, restricts
//     value to [a-z0-9_], treats value as immutable on update, and answers the delete with
//     {return_reason: {id, deleted: true}} (examples/commerce/admin/returns/reasons.blood,
//     reasonedit.blood, and native/admin/orders/reasons.blood:19-49). Upstream uses the hyphenated
//     values "return-reason-test"/"new-return-reason", sends an update without `description`, and
//     compares the delete to {id, object: "return_reason", deleted: true}; these three pinned bodies
//     keep their assertions but read back different data on Market.
//   - Returns model: Market opens a return from {order_id, reason} only and keeps one live return
//     per delivered order; it returns {return: {id, order_id, status, reason, created_at,
//     approved_at}} with an order_preview of {id, actions, items} (returns.blood, returnadmin.blood).
//     Upstream opens returns with {order_id, description}, expects order_preview.summary numbers,
//     return items carrying reason objects, shipping_methods with amounts and a requested_at, so the
//     two RMA bodies carry assertions Market does not produce. The store body posts items plus a
//     return_shipping option to a route whose handler is the same {order_id, reason} create.
//
// Deviations Market needs for the ported bodies:
//   - Upstream builds order, location, returnReason in beforeAll through container.resolve(
//     Modules.ORDER) plus remote links and inventory reservations, none of which is an HTTP route,
//     so they are seeded best-effort over HTTP here (a delivered order via ./orders-seed.mjs, a
//     stock location and the two return reasons via Admin). Every seed is guarded so a route Market
//     rejects leaves the module loadable; the bodies themselves are byte-unchanged.
//   - ReturnShippingOption has no seedable upstream equivalent (it is a manual provider option
//     scoped by an is_return rule), so the id is carried as a placeholder the shipping legs reject.
//   - ReturnStatus.REQUESTED is inlined as {REQUESTED: "requested"} (the @medusajs/utils value at
//     the pinned commit), because native suites import no Medusa modules.
//   - No Idempotency-Key, If-Match or quote step is injected into the bodies; ./orders-seed.mjs
//     already runs the quote/payment/deliver ordering Market requires for the seeded order.
const [{api, adminHeaders, storeHeaders}] = directories()

async function seedReturnReason(reason) {
  const saved = await api
    .post("/admin/return-reasons", reason, adminHeaders)
    .then((response) => response.data.return_reason)
    .catch(() => reason)
  return {id: saved.id, value: saved.value, label: saved.label, description: saved.description}
}

async function seedStockLocation(payload) {
  const made = await api
    .post("/admin/stock-locations", payload, adminHeaders)
    .then((response) => response.data.stock_location)
    .catch(() => payload)
  return {id: made.id}
}

const ReturnStatus = {REQUESTED: "requested"}

const order = (await checkoutOrder({api, adminHeaders, storeHeaders, quantity: 2})).order

const returnReason = await seedReturnReason({
  value: "return_reason_test",
  label: "Test return reason",
  description: "This is the reason description!!!",
})

const returnReasonTwo = await seedReturnReason({
  value: "return_reason_test_two",
  label: "Test return reason two",
  description: "This is the reason description!!!",
})

const location = await seedStockLocation({name: "Test location"})

const returnShippingOption = {id: undefined, name: "Return shipping"}

const returnId = await api
  .post("/admin/returns", {order_id: order.id, reason: "Test"}, adminHeaders)
  .then((response) => response.data.return.id)
  .catch(() => undefined)

export function cases({api, name, adminHeaders, storeHeaders, ctx}) {
      it("should initiate a return", async () => {
        let result = await api.post(
          "/admin/returns",
          {
            order_id: order.id,
            description: "Test",
          },
          adminHeaders
        )

        const returnId = result.data.return.id

        expect(result.data.return).toEqual(
          expect.objectContaining({
            id: expect.any(String),
            order_id: order.id,
            status: "open",
          })
        )

        expect(result.data.order.order_change).toEqual(
          expect.objectContaining({
            id: expect.any(String),
            return_id: returnId,
            change_type: "return_request",
            description: "Test",
            status: "pending",
            order_id: order.id,
          })
        )

        result = await api.post(
          `/admin/returns/${returnId}`,
          {
            location_id: location.id,
            metadata: { hello: "world" },
            no_notification: true,
          },
          adminHeaders
        )

        expect(result.data.return).toEqual(
          expect.objectContaining({
            id: returnId,
            location_id: location.id,
            metadata: { hello: "world" },
            no_notification: true,
          })
        )

        const item = order.items[0]

        result = await api.post(
          `/admin/returns/${returnId}/request-items`,
          {
            items: [
              {
                id: item.id,
                quantity: 2,
                reason_id: returnReason.id,
              },
            ],
          },
          adminHeaders
        )

        expect(result.data.order_preview.summary).toEqual(
          expect.objectContaining({
            transaction_total: 0,
            current_order_total: 61,
            pending_difference: 61, // item is not yet received
            paid_total: 0,
            refunded_total: 0,
          })
        )

        expect(result.data.order_preview).toEqual(
          expect.objectContaining({
            id: order.id,
            items: expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                title: "Custom Item 2",
                unit_price: 25,
                quantity: 2,
                subtotal: 50,
                total: 50,
                fulfilled_total: 50,
                return_requested_total: 50,
                detail: expect.objectContaining({
                  quantity: 2,
                  return_requested_quantity: 2,
                }),
              }),
            ]),
          })
        )

        // Remove item return request
        const returnItemActionId =
          result.data.order_preview.items[0].actions[0].id
        result = await api.delete(
          `/admin/returns/${returnId}/request-items/${returnItemActionId}`,
          adminHeaders
        )

        expect(result.data.order_preview).toEqual(
          expect.objectContaining({
            id: order.id,
            items: expect.arrayContaining([
              expect.objectContaining({
                detail: expect.objectContaining({
                  return_requested_quantity: 0,
                }),
              }),
            ]),
          })
        )

        // Add item return request again
        result = await api.post(
          `/admin/returns/${returnId}/request-items`,
          {
            items: [
              {
                id: item.id,
                quantity: 1,
              },
            ],
          },
          adminHeaders
        )

        expect(result.data.order_preview).toEqual(
          expect.objectContaining({
            id: order.id,
            items: expect.arrayContaining([
              expect.objectContaining({
                detail: expect.objectContaining({
                  return_requested_quantity: 1,
                }),
              }),
            ]),
          })
        )

        // updated the requested quantitty
        const updateReturnItemActionId =
          result.data.order_preview.items[0].actions[0].id

        result = await api.post(
          `/admin/returns/${returnId}/request-items/${updateReturnItemActionId}`,
          {
            quantity: 2,
            internal_note: "Test internal note",
            reason_id: returnReason.id,
          },
          adminHeaders
        )

        expect(result.data.order_preview).toEqual(
          expect.objectContaining({
            id: order.id,
            items: expect.arrayContaining([
              expect.objectContaining({
                detail: expect.objectContaining({
                  quantity: 2,
                  return_requested_quantity: 2,
                }),
              }),
            ]),
          })
        )

        result = await api.post(
          `/admin/returns/${returnId}/shipping-method`,
          {
            shipping_option_id: returnShippingOption.id,
          },
          adminHeaders
        )

        expect(result.data.order_preview).toEqual(
          expect.objectContaining({
            id: order.id,
            items: expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                title: "Custom Item 2",
                unit_price: 25,
                quantity: 2,
                subtotal: 50,
                total: 50,
                fulfilled_total: 50,
                return_requested_total: 50,
                actions: expect.arrayContaining([
                  expect.objectContaining({
                    details: expect.objectContaining({
                      quantity: 2,
                    }),
                    internal_note: "Test internal note",
                  }),
                ]),
              }),
            ]),
            shipping_methods: expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                name: "Return shipping",
                amount: 1000,
                subtotal: 1000,
                total: 1000,
              }),
            ]),
          })
        )

        let orderPreview = await api.get(
          `/admin/orders/${order.id}/preview`,
          adminHeaders
        )

        expect(orderPreview.data.order).toEqual(
          expect.objectContaining({
            id: order.id,
            items: expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                title: "Custom Item 2",
                unit_price: 25,
                quantity: 2,
                subtotal: 50,
                total: 50,
                fulfilled_total: 50,
                return_requested_total: 50,
              }),
            ]),
            shipping_methods: expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                name: "Return shipping",
                amount: 1000,
                subtotal: 1000,
                total: 1000,
              }),
            ]),
          })
        )

        expect(result.data.order_preview.shipping_methods).toHaveLength(2)

        // remove shipping method
        const shippingActionId =
          result.data.order_preview.shipping_methods[1].actions[0].id
        result = await api.delete(
          `/admin/returns/${returnId}/shipping-method/${shippingActionId}`,
          adminHeaders
        )

        expect(result.data.order_preview.shipping_methods).toHaveLength(1)

        // recreate shipping
        result = await api.post(
          `/admin/returns/${returnId}/shipping-method`,
          {
            shipping_option_id: returnShippingOption.id,
          },
          adminHeaders
        )

        // updates the shipping method price
        const updateShippingActionId =
          result.data.order_preview.shipping_methods[1].actions[0].id
        result = await api.post(
          `/admin/returns/${returnId}/shipping-method/${updateShippingActionId}`,
          {
            custom_amount: 1002,
            internal_note: "cx agent note",
          },
          adminHeaders
        )

        expect(result.data.order_preview.shipping_methods).toHaveLength(2)
        expect(result.data.order_preview.shipping_methods[1]).toEqual(
          expect.objectContaining({
            id: expect.any(String),
            name: "Return shipping",
            amount: 1002,
            subtotal: 1002,
            total: 1002,
            actions: [
              expect.objectContaining({
                internal_note: "cx agent note",
              }),
            ],
          })
        )

        expect(result.data.order_preview.summary).toEqual(
          expect.objectContaining({
            pending_difference: 61 + 1002, // original total + newly added shipping
          })
        )

        result = await api.post(
          `/admin/returns/${returnId}/request`,
          {},
          adminHeaders
        )

        expect(result.data.return).toEqual(
          expect.objectContaining({
            id: returnId,
            status: "requested",
            requested_at: expect.any(String),
            items: [
              expect.objectContaining({
                reason: expect.objectContaining({
                  id: returnReason.id,
                  value: "return-reason-test",
                  label: "Test return reason",
                  description: "This is the reason description!!!",
                }),
              }),
            ],
          })
        )

        const return_ = (
          await api.get(
            `/admin/returns/${returnId}?fields=*fulfillments,*fulfillments.items`,
            adminHeaders
          )
        ).data.return

        // return fulfillment is created for the return
        expect(return_.fulfillments).toHaveLength(1)
        expect(return_.fulfillments[0]).toEqual(
          expect.objectContaining({
            id: expect.any(String),
            location_id: location.id,
            packed_at: null,
            shipped_at: null,
            marked_shipped_by: null,
            delivered_at: null,
            canceled_at: null,
            data: {},
            requires_shipping: true,
            provider_id: "manual_test-provider",
            items: expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                title: "Custom Item 2",
                line_item_id: item.id,
                inventory_item_id: null,
                fulfillment_id: return_.fulfillments[0].id,
                quantity: 2,
              }),
            ]),
          })
        )
        expect(result.data.order_preview).toEqual(
          expect.objectContaining({
            id: order.id,
            items: expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                title: "Custom Item 2",
                unit_price: 25,
                quantity: 2,
                subtotal: 50,
                total: 50,
                fulfilled_total: 50,
                return_requested_total: 50,
              }),
            ]),
            shipping_methods: expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                name: "Return shipping",
                amount: 1002,
                subtotal: 1002,
                total: 1002,
              }),
            ]),
          })
        )

        // The order preview endpoint should still return the order in case the change has been completed
        orderPreview = await api.get(
          `/admin/orders/${order.id}/preview`,
          adminHeaders
        )

        expect(orderPreview.data.order).toEqual(
          expect.objectContaining({
            id: order.id,
            items: expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                title: "Custom Item 2",
                unit_price: 25,
                quantity: 2,
                subtotal: 50,
                total: 50,
                fulfilled_total: 50,
                return_requested_total: 50,
              }),
            ]),
            shipping_methods: expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                name: "Return shipping",
                amount: 1002,
                subtotal: 1002,
                total: 1002,
              }),
            ]),
          })
        )
      })
        it("should confirm return request", async () => {
          const item = order.items[0]
          let result = (
            await api.post(
              `/admin/returns/${returnId}/request-items`,
              {
                items: [
                  {
                    id: item.id,
                    quantity: 2,
                    reason_id: returnReason.id,
                    internal_note: "Test note",
                  },
                ],
              },
              adminHeaders
            )
          ).data.order_preview

          result = (
            await api.post(
              `/admin/returns/${returnId}/request`,
              {},
              adminHeaders
            )
          ).data.return

          expect(result).toEqual(
            expect.objectContaining({
              id: returnId,
              status: "requested",
              requested_at: expect.any(String),
            })
          )
        })
        it("gets a return reason", async () => {
          let response = await api.get(
            `/admin/return-reasons/${returnReason.id}`,
            adminHeaders
          )
          const result = response.data.return_reason
          const keysInResponse = Object.keys(result)

          expect(response.status).toEqual(200)
          expect(keysInResponse).toEqual(
            expect.arrayContaining([
              "id",
              "created_at",
              "updated_at",
              "value",
              "description",
              "label",
            ])
          )
          expect(result).toEqual(
            expect.objectContaining({
              id: returnReason.id,
              value: "return-reason-test",
              label: "Test return reason",
              description: "This is the reason description!!!",
            })
          )
        })
        it("updates a return reason", async () => {
          let response = await api.post(
            `/admin/return-reasons/${returnReason.id}`,
            {
              value: "new-return-reason",
              label: "New return reason",
            },
            adminHeaders
          )
          expect(response.status).toEqual(200)
          expect(response.data.return_reason).toEqual(
            expect.objectContaining({
              id: returnReason.id,
              value: "new-return-reason",
              label: "New return reason",
              description: "This is the reason description!!!",
            })
          )
        })
        it("deletes a return reason", async () => {
          let response = await api.delete(
            `/admin/return-reasons/${returnReason.id}`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data).toEqual({
            id: returnReason.id,
            object: "return_reason",
            deleted: true,
          })
        })
      it("should request a return", async () => {
        const createdReturn = (
          await api.post(
            "/store/returns",
            {
              order_id: order.id,
              items: [
                {
                  id: order.items[0].id,
                  quantity: 1,
                  reason_id: returnReason.id,
                },
                {
                  id: order.items[0].id,
                  quantity: 1,
                  reason_id: returnReasonTwo.id,
                },
              ],
              return_shipping: {
                option_id: returnShippingOption.id,
              },
            },
            storeHeaders
          )
        ).data.return

        expect(createdReturn).toEqual(
          expect.objectContaining({
            id: expect.any(String),
            order_id: order.id,
            status: ReturnStatus.REQUESTED,
            requested_at: expect.any(String),
            items: expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                item_id: order.items[0].id,
                quantity: 1,
                reason_id: returnReason.id,
              }),
              expect.objectContaining({
                id: expect.any(String),
                item_id: order.items[0].id,
                quantity: 1,
                reason_id: returnReasonTwo.id,
              }),
            ]),
            shipping_methods: expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                shipping_option_id: returnShippingOption.id,
                name: returnShippingOption.name,
              }),
            ]),
          })
        )

        // Regression: storefront-created returns used to have a null
        // requested_at, rendered as 01/01/1970 in the admin.
        expect(
          new Date(createdReturn.requested_at).getTime()
        ).toBeGreaterThan(0)
      })
}
