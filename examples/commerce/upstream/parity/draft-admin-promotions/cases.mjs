import {it} from "node:test"
import {expect} from "expect"

// Slice draft-admin-promotions: the promotion surface of the draft-order edit lifecycle. Medusa
// links a code, adds items afterwards and expects the preview to recompute the adjustments, and it
// applies eligible automatic promotions without any linked code at all. No other suite in this
// folder pins these five declarations, so they are filed here byte-exactly from
// integration-tests/http/__tests__/draft-order/admin/draft-order.spec.ts at Medusa v2.25.6
// (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9):
//   1133-1219  should recompute adjustments when adding items after promotions
//   1270-1356  should apply and remove shipping method adjustments for a shipping promotion
//   1385-1485  should apply an eligible automatic item promotion ... without a linked promotion
//   1487-1535  should apply an eligible automatic shipping promotion ... without a linked promotion
//   1721-1816  should apply the promotion only to items matching the product tag rule
//
// The draft snapshot carries at most one promo_codes entry and converts it into a single flat
// discount, so items[].adjustments, shipping_methods[].adjustments, discount_total split by
// target and is_automatic evaluation have no native path today. Assertions are untouched.
export function cases({api, adminHeaders, testDraftOrder, product, promotion, tag,
                       taggedVariant, untaggedVariant, shippingOption}) {
        it("should recompute adjustments when adding items after promotions", async () => {
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            {},
            adminHeaders
          )

          let response = await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
            {
              items: [{ variant_id: product.variants[0].id, quantity: 1 }],
            },
            adminHeaders
          )

          let preview = response.data.draft_order_preview
          let firstItem = preview.items.find(
            (item) => item.variant_id === product.variants[0].id
          )

          expect(preview.discount_total).toBe(0)
          expect(firstItem?.discount_total ?? 0).toBe(0)
          expect(firstItem?.adjustments ?? []).toHaveLength(0)

          response = await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/promotions`,
            {
              promo_codes: [promotion.code],
            },
            adminHeaders
          )

          preview = response.data.draft_order_preview
          firstItem = preview.items.find(
            (item) => item.variant_id === product.variants[0].id
          )

          expect(preview.discount_total).toBe(100)
          expect(firstItem?.discount_total).toBe(100)
          expect(firstItem?.adjustments).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                code: promotion.code,
                amount: 100,
                promotion_id: promotion.id,
              }),
            ])
          )

          response = await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
            {
              items: [{ variant_id: product.variants[1].id, quantity: 1 }],
            },
            adminHeaders
          )

          preview = response.data.draft_order_preview
          const itemsByVariant = new Map(
            preview.items.map((item) => [item.variant_id, item])
          )

          const firstItemAfter = itemsByVariant.get(product.variants[0].id)
          const secondItemAfter = itemsByVariant.get(product.variants[1].id)

          expect(preview.discount_total).toBe(200)
          expect(firstItemAfter?.discount_total).toBe(100)
          expect(secondItemAfter?.discount_total).toBe(100)
          expect(firstItemAfter?.adjustments).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                code: promotion.code,
                amount: 100,
                promotion_id: promotion.id,
              }),
            ])
          )
          expect(secondItemAfter?.adjustments).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                code: promotion.code,
                amount: 100,
                promotion_id: promotion.id,
              }),
            ])
          )
        })
        it("should apply and remove shipping method adjustments for a shipping promotion", async () => {
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            {},
            adminHeaders
          )
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
            { items: [{ variant_id: product.variants[0].id, quantity: 1 }] },
            adminHeaders
          )
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/shipping-methods`,
            { shipping_option_id: shippingOption.id },
            adminHeaders
          )

          const preview = (
            await api.post(
              `/admin/draft-orders/${testDraftOrder.id}/edit/promotions`,
              { promo_codes: [promotion.code] },
              adminHeaders
            )
          ).data.draft_order_preview

          expect(preview.shipping_methods[0].adjustments).toEqual([
            expect.objectContaining({
              code: promotion.code,
              amount: 5,
              promotion_id: promotion.id,
            }),
          ])

          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )

          const fields =
            "+promotions.code,+shipping_discount_total,+shipping_methods.adjustments.*"

          let draftOrder = (
            await api.get(
              `/admin/draft-orders/${testDraftOrder.id}?fields=${fields}`,
              adminHeaders
            )
          ).data.draft_order

          expect(draftOrder.promotions).toEqual([
            expect.objectContaining({ code: promotion.code }),
          ])
          expect(draftOrder.shipping_discount_total).toBeGreaterThan(0)
          expect(draftOrder.shipping_methods[0].adjustments).toEqual([
            expect.objectContaining({
              code: promotion.code,
              amount: 5,
              promotion_id: promotion.id,
            }),
          ])

          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            {},
            adminHeaders
          )
          await api.delete(
            `/admin/draft-orders/${testDraftOrder.id}/edit/promotions`,
            { data: { promo_codes: [promotion.code] }, ...adminHeaders }
          )
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )

          draftOrder = (
            await api.get(
              `/admin/draft-orders/${testDraftOrder.id}?fields=${fields}`,
              adminHeaders
            )
          ).data.draft_order

          expect(draftOrder.promotions).toEqual([])
          expect(draftOrder.shipping_discount_total).toBe(0)
          expect(draftOrder.shipping_methods[0].adjustments).toEqual([])
        })
        it("should apply an eligible automatic item promotion when items are added and updated without a linked promotion", async () => {
          const promotion = (
            await api.post(
              "/admin/promotions",
              {
                code: "AUTO-ITEMS",
                type: "standard",
                status: "active",
                is_automatic: true,
                is_tax_inclusive: true,
                application_method: {
                  type: "fixed",
                  target_type: "items",
                  allocation: "each",
                  currency_code: "usd",
                  value: 100,
                  max_quantity: 5,
                },
              },
              adminHeaders
            )
          ).data.promotion

          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            {},
            adminHeaders
          )

          let preview = (
            await api.post(
              `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
              { items: [{ variant_id: product.variants[0].id, quantity: 1 }] },
              adminHeaders
            )
          ).data.draft_order_preview

          let item = preview.items.find(
            (i) => i.variant_id === product.variants[0].id
          )

          expect(item.adjustments).toEqual([
            expect.objectContaining({
              code: promotion.code,
              amount: 100,
              promotion_id: promotion.id,
            }),
          ])

          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            {},
            adminHeaders
          )

          preview = (
            await api.post(
              `/admin/draft-orders/${testDraftOrder.id}/edit/items/item/${item.id}`,
              { quantity: 2 },
              adminHeaders
            )
          ).data.draft_order_preview

          item = preview.items.find((i) => i.id === item.id)

          expect(item.adjustments).toEqual([
            expect.objectContaining({
              code: promotion.code,
              amount: 200,
              promotion_id: promotion.id,
            }),
          ])

          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )

          const draftOrder = (
            await api.get(
              `/admin/draft-orders/${testDraftOrder.id}?fields=+discount_total,+items.adjustments.*`,
              adminHeaders
            )
          ).data.draft_order

          expect(draftOrder.discount_total).toBe(200)
          expect(draftOrder.items[0].adjustments).toEqual([
            expect.objectContaining({
              code: promotion.code,
              amount: 200,
              promotion_id: promotion.id,
            }),
          ])
        })
        it("should apply an eligible automatic shipping promotion when a shipping method is added without a linked promotion", async () => {
          const promotion = (
            await api.post(
              "/admin/promotions",
              {
                code: "AUTO-SHIPPING",
                type: "standard",
                status: "active",
                is_automatic: true,
                application_method: {
                  type: "percentage",
                  target_type: "shipping_methods",
                  allocation: "each",
                  currency_code: "usd",
                  value: 100,
                  max_quantity: 1,
                },
              },
              adminHeaders
            )
          ).data.promotion

          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            {},
            adminHeaders
          )
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
            { items: [{ variant_id: product.variants[0].id, quantity: 1 }] },
            adminHeaders
          )

          const preview = (
            await api.post(
              `/admin/draft-orders/${testDraftOrder.id}/edit/shipping-methods`,
              { shipping_option_id: shippingOption.id },
              adminHeaders
            )
          ).data.draft_order_preview

          expect(preview.shipping_methods[0].adjustments).toEqual([
            expect.objectContaining({
              code: promotion.code,
              amount: 5,
              promotion_id: promotion.id,
            }),
          ])
        })
        it("should apply the promotion only to items matching the product tag rule", async () => {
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
                  variant_id: taggedVariant.id,
                  quantity: 1,
                },
                {
                  variant_id: untaggedVariant.id,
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

          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            {},
            adminHeaders
          )

          const response = await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/promotions`,
            { promo_codes: [promotion.code] },
            adminHeaders
          )

          expect(response.status).toBe(200)

          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )

          const order = (
            await api.get(
              `/admin/draft-orders/${testDraftOrder.id}?fields=+discount_total,+item_discount_total,+items.discount_total,+items.discount_tax_total,+items.adjustments.*`,
              adminHeaders
            )
          ).data.draft_order

          const preview = response.data.draft_order_preview
          const taggedItem = preview.items.find(
            (item) => item.product_id === taggedProduct.id
          )
          const untaggedItem = preview.items.find(
            (item) => item.product_id === untaggedProduct.id
          )

          expect(taggedItem?.adjustments?.length).toBe(1)
          expect(taggedItem?.adjustments?.[0]).toEqual(
            expect.objectContaining({
              code: promotion.code,
            })
          )
          expect(untaggedItem?.adjustments?.length ?? 0).toBe(0)
          const taggedDiscountTotal = taggedItem?.discount_total ?? 0
          // 5 * (1 + taxRate / 100)
          expect(taggedDiscountTotal).toBe(5.1)
          expect(preview.item_discount_total).toBe(5.1)
          expect(preview.discount_total).toBe(5.1)
          expect(untaggedItem?.discount_total ?? 0).toBe(0)

          const taggedOrderItem = order.items.find(
            (item) => item.product_id === taggedProduct.id
          )
          const untaggedOrderItem = order.items.find(
            (item) => item.product_id === untaggedProduct.id
          )

          expect(taggedOrderItem?.adjustments?.length).toBe(1)
          expect(taggedOrderItem?.adjustments?.[0]).toEqual(
            expect.objectContaining({
              code: promotion.code,
            })
          )
          expect(untaggedOrderItem?.adjustments?.length ?? 0).toBe(0)
          expect(order.item_discount_total).toBe(5.1)
          expect(order.discount_total).toBe(5.1)
        })
}
