// Native Admin return-shipping contract slice. The three bodies below are byte-exact copies of the
// Medusa v2.25.6 Admin returns spec at commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9, pinned in
// return.ranges.json and re-verified against the git objects by source-check.mjs in this folder.
// Do not edit the pinned region.
//
// Upstream hangs these bodies off two describes that each open a draft return in their own
// beforeEach (returns.spec.ts:1221 and returns.spec.ts:1336). The hook here plays that part: it
// re-binds `order` and `returnId` from the provisioner return.test.mjs supplies, so every Market
// call, seeding included, stays in the runner. The second parameter of cases() is the only legal
// place to keep the deps, because source-check.mjs requires the last line before the first body to
// end in "{", which forbids any statement of ours inside the opened function.
import {beforeEach, it} from "node:test"
import assert from "node:assert/strict"
import {expect} from "expect"

let deps
let api
let adminHeaders
let order
let returnId
let returnReason
let returnShippingOption

function bind(next) {
  assert.ok(next?.api, "the runner must supply the Market client")
  assert.ok(next?.provision, "the runner must supply the per-body return provisioner")
  deps = next
}

beforeEach(async () => {
  api = deps.api
  adminHeaders = deps.adminHeaders
  returnReason = deps.returnReason
  returnShippingOption = deps.returnShippingOption
  assert.ok(returnReason?.id, "the runner must seed a return reason the bodies can name")
  assert.ok(returnShippingOption?.id, "the runner must seed a return shipping option to select")
  const fixture = await deps.provision()
  order = fixture.order
  returnId = fixture.returnId
})

export function cases(next, _bound = bind(next)) {
        it("should confirm return request with shipping", async () => {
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
              `/admin/returns/${returnId}/shipping-method`,
              {
                shipping_option_id: returnShippingOption.id,
              },
              adminHeaders
            )
          ).data.order_preview

          expect(result).toEqual(
            expect.objectContaining({
              id: order.id,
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
        it("should confirm return request with shipping", async () => {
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
              `/admin/returns/${returnId}/shipping-method`,
              {
                shipping_option_id: returnShippingOption.id,
              },
              adminHeaders
            )
          ).data.order_preview

          expect(result).toEqual(
            expect.objectContaining({
              id: order.id,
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
}
