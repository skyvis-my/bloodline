import {it} from "node:test"
import {expect} from "expect"
import {randomUUID} from "node:crypto"
import {directories} from "../../currency/currency-fixture.mjs"
import {checkoutOrder} from "./orders-seed.mjs"

// Slice order-edit-promotions: the Admin order-edit adjustment surface of
// integration-tests/http/__tests__/order-edits/order-edits.spec.ts, describe("Order Edits
// promotions") (1542-3170), pinned to Medusa v2.25.6 commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9. Ten bodies sit in that describe; six are ported
// unchanged below and four are recorded in the skip list. Lines 380-1541 belong to the
// order-edits slice and are untouched here.
//
// Ported, in file order, from the same describe:
//   1645-1729   should update adjustments when adding a new item
//   1897-1981   should update adjustments when updating an item
//   1983-2099   should update adjustments when removing an item
//   2101-2365   should update adjustments correctly when adding items in 2 consecutive order edits
//   2606-2734   should update adjustments when adding then updating then removing the original item
//   2736-2821   should not create adjustments when adding a new item if promotion is disabled
//
// Skipped, with the blocker each carries; every range is that body's own lines at the pinned commit.
// - order-edit-promotions 1731-1895 (should apply customer group and collection rules on new items):
//   the body itself mints its subject with `orderModule.createOrders({...})` (1812-1842, the module
//   the beforeEach resolves at 1577) and binds the promotion to it with
//   `remoteLink.create({[Modules.ORDER]: ..., [Modules.PROMOTION]: ...})` (1844-1847). Neither call
//   has an Admin route: Market only creates orders through checkout, so the order that carries the
//   buy-rule line and the customer id cannot be filed over HTTP without editing the body.
// - order-edit-promotions 2367-2604 (should update adjustments correctly when 2 promotions are
//   applied): opens with `generatePublishableKey(container)` and re-binds `storeHeaders` to the
//   minted key (2368-2369), which needs a module container and drops the Bearer store identity
//   Market authenticates with; it then creates a payment collection and completes the cart with
//   those headers and no quote step, no If-Match cart version and no Idempotency-Key, all three of
//   which Market requires before payment collection and completion (orders-seed.mjs 56-76).
// - order-edit-promotions 2823-2990 (should add, remove, and add buy-get adjustment...): the body
//   resolves the promotion module itself (2824 `container.resolve(Modules.PROMOTION)`), recreates
//   the fixture through `promotionModule.createPromotions` (2826), `orderModule.createOrders`
//   (2861) and `remoteLink.create` (2919), and carries the TypeScript annotations and non-null
//   assertions `const orderModule: IOrderModuleService = ...` (2857) and `appliedPromotion.code!`
//   (2881, 2910). No JS copy keeps those lines byte-exact.
// - order-edit-promotions 2992-3170 (should maintain shipping method adjustments...): same shape -
//   `promotionModule.createPromotions` (2994), `orderModule.createOrderShippingMethodAdjustments`
//   (3058), `remoteLink.create` (3071) and two @ts-ignore comments on the order it builds, plus five
//   `shippingPromotion.code!` non-null assertions, so neither the container seeding nor the
//   TypeScript survives an unchanged copy.
//
// What the shared beforeEach (1548-1643) does and how the fixture below replaces it over HTTP:
// it resolves Modules.PROMOTION and Modules.ORDER, creates the 10 %-off-across-order promotion with
// `promotionModule.createPromotions`, links that promotion to the module-minted order with
// `remoteLink.create`, writes the line's tax line with `createOrderLineItemTaxLines` and its
// promotion adjustment with `createOrderLineItemAdjustments`. There is no route for the link, the
// tax-line write or the adjustment write, so the fixture files the promotion through
// POST /admin/promotions before checkout and lets Market apply it, which is the same contract from
// the other side. The ported bodies are unchanged either way, so where Market cannot reach the
// number upstream asserts, that gap is what the run records.
//
// Deviations Market needs, and what stays open for the lead:
// - Idempotency-Key, If-Match and the quote step live in the seeding helper only
//   (orders-seed.mjs 56-76): every request a ported body makes is an Admin route
//   (POST /admin/order-edits, POST /admin/order-changes/{id}, POST and DELETE
//   /admin/order-edits/{id}/items[...], POST /admin/order-edits/{id}/confirm,
//   POST /admin/promotions/{id}), none of which Market guards.
// - The promotion is `is_automatic: true` here. Upstream never sets it, because remoteLink.create
//   binds the promotion to the order by hand; an automatic ACTIVE standard promotion is the only
//   way Market's pricing engine reaches the same state through HTTP, and it is the shape the parity
//   promotion seeds file (parity/promotions/run.test.mjs:18 and :86, marketSeedPayload). The
//   application_method keeps upstream's percentage/across/order/USD document, which Market's
//   registries accept (admin/pricing/pricerules.blood:76 METHODS holds percentage, :78 TARGETS holds
//   order, :80 ALLOCATIONS holds across).
// - Upstream's `original_total` carries the 10 % tax line the beforeEach files per item
//   (10 -> 11, 22 -> 24.2). Market quotes tax from the compiled tenant store setting
//   `store.tax_bps` (admin/configuration/config.blood:9,14 and admin/cart/workflow.blood:35) and a
//   slice cannot set it over HTTP, so these totals only hold on a tenant whose rate is 1000 bps.
//   The same is true of the `amount: 1` and `amount: 1.2` adjustment legs, which follow from the
//   quoted subtotal rather than a written adjustment row.
// - guides/parity/p11_aftersales/02-native-audit.md:249 and 03-checks-index.md:174 record the
//   promotion engine as not integrated with order changes in the claims and exchanges contexts
//   (carry_over_promotions there is MISSING). Whether POST /admin/order-changes/{id}
//   {carry_over_promotions: true} (operations.blood:247, OrderActionsApply) then makes an added
//   edit line pick up a promotion adjustment is the open question these six bodies answer.
// - `version: 1`, `version: 2` and `version: 3` on the adjustment documents are the order-change
//   versions upstream bumps per confirmed edit. Market recomputes the line's adjustments against the
//   cart pricing snapshot it takes on confirmation (native/admin/pricing/snapshot.sql:3, and the
//   snapshot-and-promotion consistency work in HEAD 5186e606), so the same edit sequence should
//   report 1, 2 and 3; bodies 1897-1981 and 2101-2365 are the ones that measure it.
// - Amount units. The Admin order projection scales stored amounts by 100 on reads
//   (native/admin/orders/61_owner.sql:275 for adjustment amounts, :415 for `unit_price`), so a line
//   Market priced at 10 reads back 1000 while every pinned assertion here compares the major-unit
//   figure upstream reports (original_total 11, total 9.9, adjustment amount 1). The fixture seeds
//   the same numbers upstream uses, because the store side of orders-seed.mjs quotes those; the unit
//   difference is therefore a property of the read, and it is the first thing these six bodies will
//   show. It is left visible rather than papered over by rescaling the seed.
// - The six bodies share one order and one promotion, because the fixture is built while this module
//   evaluates and the contract allows nothing between two pinned bodies. Upstream rebuilds both in a
//   beforeEach. The bodies therefore run in pinned order against a cumulative state: 2101-2365
//   confirms two edits on `order`, and 2736-2821 then disables the promotion on whatever the
//   earlier bodies left behind.
const [{api: seedApi, adminHeaders: seedAdminHeaders, storeHeaders: seedStoreHeaders}] = directories()

const unique = randomUUID().slice(0, 8)

// The 10 %-off-across-order promotion upstream's beforeEach builds at 1552-1564. Market takes the
// same document through POST /admin/promotions (operations.blood:1145 .PricerulesCreate, max_body
// admin.pricerules.BODY_BYTES = 65536 per route_contract_tests.blood:498) and applies an automatic
// active standard promotion while it quotes the cart, so this is filed before checkout.
const appliedPromotion = (
  await seedApi.post(
    "/admin/promotions",
    {
      code: "PROMOTION_APPLIED_" + unique,
      type: "standard",
      status: "active",
      is_automatic: true,
      application_method: {
        type: "percentage",
        target_type: "order",
        allocation: "across",
        value: 10,
        currency_code: "usd",
        target_rules: [],
      },
    },
    seedAdminHeaders
  )
).data.promotion

// The subject order: one line of quantity 1 at unit price 10, which is what 1580-1611 builds with
// orderModule.createOrders and what every assertion below derives from (original_total 11, total
// 9.9 once the 10 % promotion and the 10 % tax leg are on it). checkoutOrder quotes, pays, completes
// and delivers that line, so Market accepts the edits that follow; the promotion is filed above, so
// the discount arrives with the quote instead of a hand-written adjustment row.
const {salesChannel, order} = await checkoutOrder({
  api: seedApi,
  adminHeaders: seedAdminHeaders,
  storeHeaders: seedStoreHeaders,
  quantity: 1,
  price: 10,
})

// beforeAll (141-165) files the same product: one published variant, priced 12, inventory unmanaged
// so the edit does not need a reservation. The ported bodies add it by variant id and read its
// adjustment back, and 2736-2821 expects it to be the only new line.
const productExtra = (
  await seedApi.post(
    "/admin/products",
    {
      title: "Extra product " + unique,
      status: "published",
      options: [{title: "size", values: ["large"]}],
      variants: [
        {
          title: "my variant",
          sku: "oep-" + unique,
          options: {size: "large"},
          manage_inventory: false,
          prices: [{currency_code: "usd", amount: 12}],
        },
      ],
    },
    seedAdminHeaders
  )
).data.product

// Upstream files its products inside the channel without naming it; Market only quotes a variant the
// cart's channel carries, so the added line is attached the way native/variants.test.mjs:22 does.
await seedApi.post(
  "/admin/sales-channels/" + salesChannel.id + "/products",
  {add: [productExtra.id]},
  seedAdminHeaders
)

export function cases({api, name, adminHeaders, storeHeaders, ctx}) {
      it("should update adjustments when adding a new item", async () => {
        let result = await api.post(
          "/admin/order-edits",
          {
            order_id: order.id,
            description: "Test",
          },
          adminHeaders
        )

        // allow carry over promotions flag on the edit
        const orderChangeId = result.data.order_change.id
        await api.post(
          `/admin/order-changes/${orderChangeId}`,
          {
            carry_over_promotions: true,
          },
          adminHeaders
        )

        const orderId = result.data.order_change.order_id

        result = (await api.get(`/admin/orders/${orderId}`, adminHeaders)).data
          .order

        expect(result.original_total).toEqual(11) // $10 + 10% tax
        expect(result.total).toEqual(10 * 0.9 * 1.1) // ($10 - 10% discount) + 10% tax

        // Add item with price $12, 10% discount and 10% tax
        result = (
          await api.post(
            `/admin/order-edits/${orderId}/items`,
            {
              items: [
                {
                  variant_id: productExtra.variants[0].id,
                  quantity: 1,
                },
              ],
            },
            adminHeaders
          )
        ).data.order_preview

        // two items of $12 and $10 and 10% discount -> subtotal is $22 - 10% discount = $19.8
        // Aside from this there is a tax rate of 10%, which adds (19.8 / 10 = $1.98)
        // Total is $19.8 + $1.98 = $21.78
        expect(result.total).toEqual(21.78)
        expect(result.original_total).toEqual(24.2) // $22 + 10% tax

        // Confirm that the adjustment values are correct
        const adjustments = result.items[0].adjustments
        const adjustments2 = result.items[1].adjustments
        expect(adjustments).toEqual([
          expect.objectContaining({
            amount: 1,
          }),
        ])
        expect(adjustments2).toEqual([
          expect.objectContaining({
            amount: 1.2,
          }),
        ])

        const orderResult = (
          await api.get(`/admin/orders/${orderId}`, adminHeaders)
        ).data.order

        // confirm original order is not updated
        expect(orderResult.total).toEqual(9.9) //  initial item 10$ and 10% discount and 10% tax
        expect(orderResult.original_total).toEqual(11) // initial item 10$ + 10% tax

        await api.post(
          `/admin/order-edits/${orderId}/confirm`,
          {},
          adminHeaders
        )

        const orderResult2 = (
          await api.get(`/admin/orders/${orderId}`, adminHeaders)
        ).data.order

        expect(orderResult2.total).toEqual(21.78)
        expect(orderResult2.original_total).toEqual(24.2)
      })
      it("should update adjustments when updating an item", async () => {
        let result = await api.post(
          "/admin/order-edits",
          {
            order_id: order.id,
            description: "Test",
          },
          adminHeaders
        )

        const orderId = result.data.order_change.order_id

        // allow carry over promotions flag on the edit
        const orderChangeId = result.data.order_change.id
        await api.post(
          `/admin/order-changes/${orderChangeId}`,
          {
            carry_over_promotions: true,
          },
          adminHeaders
        )

        const item = order.items[0]

        result = (await api.get(`/admin/orders/${orderId}`, adminHeaders)).data
          .order

        expect(result.original_total).toEqual(11) // $10 + 10% tax
        expect(result.total).toEqual(9.9) // ($10 - 10% discount) + 10% tax = 9 + 0.9 = 9.9

        let adjustments = result.items[0].adjustments

        expect(adjustments).toEqual([
          expect.objectContaining({
            amount: 1,
            item_id: item.id,
            version: 1,
          }),
        ])

        // Update item quantity
        result = (
          await api.post(
            `/admin/order-edits/${orderId}/items/item/${item.id}`,
            {
              quantity: 2,
            },
            adminHeaders
          )
        ).data.order_preview

        expect(result.original_total).toEqual(22) // $20 + 10% tax
        expect(result.total).toEqual(19.8) // ($20 - 10% discount) + 10% tax = 18 + 1.8 = 19.8

        adjustments = result.items[0].adjustments

        expect(adjustments).toEqual([
          expect.objectContaining({
            amount: 2,
            item_id: item.id,
            // version: 2,
          }),
        ])

        const orderResult = (
          await api.get(`/admin/orders/${orderId}`, adminHeaders)
        ).data.order

        // confirm original order is not updated
        expect(orderResult.original_total).toEqual(11)
        expect(orderResult.total).toEqual(9.9)

        await api.post(
          `/admin/order-edits/${orderId}/confirm`,
          {},
          adminHeaders
        )

        const orderResult2 = (
          await api.get(`/admin/orders/${orderId}`, adminHeaders)
        ).data.order

        expect(orderResult2.original_total).toEqual(22)
        expect(orderResult2.total).toEqual(19.8)
      })
      it("should update adjustments when removing an item", async () => {
        let result = await api.post(
          "/admin/order-edits",
          {
            order_id: order.id,
            description: "Test",
          },
          adminHeaders
        )

        const orderId = result.data.order_change.order_id

        // allow carry over promotions flag on the edit
        const orderChangeId = result.data.order_change.id
        await api.post(
          `/admin/order-changes/${orderChangeId}`,
          {
            carry_over_promotions: true,
          },
          adminHeaders
        )

        const item = order.items[0]

        result = (await api.get(`/admin/orders/${orderId}`, adminHeaders)).data
          .order

        expect(result.original_total).toEqual(11) // $10 + 10% tax
        expect(result.total).toEqual(9.9) // ($10 - 10% discount) + 10% tax = 9 + 0.9 = 9.9

        let adjustments = result.items[0].adjustments

        expect(adjustments).toEqual([
          expect.objectContaining({
            amount: 1,
            item_id: item.id,
          }),
        ])

        result = (
          await api.post(
            `/admin/order-edits/${orderId}/items`,
            {
              items: [
                {
                  variant_id: productExtra.variants[0].id,
                  quantity: 1,
                },
              ],
            },
            adminHeaders
          )
        ).data.order_preview

        const orderItems = result.items

        expect(orderItems).toEqual([
          expect.objectContaining({
            adjustments: [
              expect.objectContaining({
                amount: 1,
                item_id: item.id,
              }),
            ],
          }),
          expect.objectContaining({
            adjustments: [
              expect.objectContaining({
                amount: 1.2,
              }),
            ],
          }),
        ])

        const newItem = result.items.find(
          (item) => item.variant_id === productExtra.variants[0].id
        )

        const actionId = newItem.actions[0].id

        result = (
          await api.delete(
            `/admin/order-edits/${orderId}/items/${actionId}`,
            adminHeaders
          )
        ).data.order_preview

        adjustments = result.items[0].adjustments

        expect(adjustments).toEqual([
          expect.objectContaining({
            amount: 1,
            item_id: item.id,
          }),
        ])

        const orderResult = (
          await api.get(`/admin/orders/${orderId}`, adminHeaders)
        ).data.order

        // confirm original order is not updated
        expect(orderResult.total).toEqual(9.9)
        expect(orderResult.original_total).toEqual(11)

        await api.post(
          `/admin/order-edits/${orderId}/confirm`,
          {},
          adminHeaders
        )

        const orderResult2 = (
          await api.get(`/admin/orders/${orderId}`, adminHeaders)
        ).data.order

        expect(orderResult2.total).toEqual(9.9)
        expect(orderResult2.original_total).toEqual(11)
      })
      it("should update adjustments correctly when adding items in 2 consecutive order edits", async () => {
        // 1. Create the first order edit
        let response = await api.post(
          "/admin/order-edits",
          {
            order_id: order.id,
            description: "First order edit",
          },
          adminHeaders
        )
        const orderChange1 = response.data.order_change

        // allow carry over promotions flag on the edit
        const orderChangeId = response.data.order_change.id
        await api.post(
          `/admin/order-changes/${orderChangeId}`,
          {
            carry_over_promotions: true,
          },
          adminHeaders
        )

        // 2. Add a new item in the first edit
        response = await api.post(
          `/admin/order-edits/${orderChange1.order_id}/items`,
          {
            items: [
              {
                variant_id: productExtra.variants[0].id,
                quantity: 1,
              },
            ],
          },
          adminHeaders
        )
        let orderEditPreview1 = response.data.order_preview

        const originalItem = orderEditPreview1.items.find(
          (i) => i.variant_id === order.items[0].variant_id
        )
        const addedItem1 = orderEditPreview1.items.find(
          (i) => i.variant_id === productExtra.variants[0].id
        )
        expect(addedItem1).toBeDefined()
        expect(addedItem1.quantity).toBe(1)
        expect(orderEditPreview1.items.length).toBe(2)

        // Validate adjustments for added item in edit 1
        expect(addedItem1.adjustments).toEqual([
          expect.objectContaining({
            item_id: addedItem1.id,
            amount: 1.2,
          }),
        ])

        // Validate total and original total after first edit
        // original: $10 (orig item) + $12 (added) = $22 → 10% tax = $2.2 → 24.2
        // promo: -$1 (orig item), -$1.2 (added) → subtotal $19.8, 10% = 1.98 → 21.78
        expect(orderEditPreview1.original_total).toBeCloseTo(24.2)
        expect(orderEditPreview1.total).toBeCloseTo(21.78)

        // 3. Confirm the first order edit
        response = await api.post(
          `/admin/order-edits/${orderChange1.order_id}/confirm`,
          {},
          adminHeaders
        )
        expect(response.status).toBe(200)

        // validate order
        let orderResult = (
          await api.get(`/admin/orders/${order.id}`, adminHeaders)
        ).data.order
        expect(orderResult.original_total).toEqual(24.2)
        expect(orderResult.total).toEqual(21.78)

        expect(orderResult.items).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: originalItem.id,
              adjustments: expect.arrayContaining([
                expect.objectContaining({
                  item_id: originalItem.id,
                  amount: 1,
                  version: 2,
                }),
              ]),
            }),
            expect.objectContaining({
              id: addedItem1.id,
              adjustments: expect.arrayContaining([
                expect.objectContaining({
                  item_id: addedItem1.id,
                  amount: 1.2,
                  version: 2,
                }),
              ]),
            }),
          ])
        )

        // 4. Create the second order edit
        response = await api.post(
          "/admin/order-edits",
          {
            order_id: order.id,
            description: "Second order edit",
          },
          adminHeaders
        )
        const orderChange2 = response.data.order_change
        await api.post(
          `/admin/order-changes/${orderChange2.id}`,
          {
            carry_over_promotions: true,
          },
          adminHeaders
        )

        // 5. Add another productExtra item
        response = await api.post(
          `/admin/order-edits/${orderChange2.order_id}/items`,
          {
            items: [
              {
                variant_id: productExtra.variants[0].id,
                quantity: 2,
              },
            ],
          },
          adminHeaders
        )

        let orderEditPreview2 = response.data.order_preview

        // Adjustments should account for all quantity
        // The individual adjustment for this add: -$1.2 per quantity added (for second edit), but for a 3-quantity line, adjustment stack
        // We must find the two promo adjustments (from first and second edit): -$1.2 (from before, quantity 1), -$2.4 (from just now, quantity 2)
        // Check that at least two adjustments exist with matching amount
        expect(orderEditPreview2.items).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: originalItem.id,
              adjustments: expect.arrayContaining([
                expect.objectContaining({
                  item_id: originalItem.id,
                  amount: 1,
                  // version: 3,
                }),
              ]),
            }),
            // added in 1st edit
            expect.objectContaining({
              id: expect.any(String),
              adjustments: expect.arrayContaining([
                expect.objectContaining({
                  item_id: expect.any(String),
                  amount: 1.2,
                  // version: 3,
                }),
              ]),
            }),
            // added in 2nd edit
            expect.objectContaining({
              id: expect.any(String),
              adjustments: expect.arrayContaining([
                expect.objectContaining({
                  item_id: expect.any(String),
                  amount: 2.4,
                  // version: 3,
                }),
              ]),
            }),
          ])
        )
        // Validate totals after the second edit with explicit numbers
        // Original: $10 (orig) + $12*3 (added, 3 qty) = 10+36=46; 46*0.1=4.6 tax -> 50.6
        // Promos: -$1 (orig), -$1.2 (first add), -$2.4 (second add, 2 qty * 1.2)
        // subtotal after promos: 46 - 1 - 1.2 - 2.4 = 41.4; 41.4*0.1=4.14 tax -> total: 45.54
        expect(orderEditPreview2.original_total).toBeCloseTo(50.6)
        expect(orderEditPreview2.total).toBeCloseTo(45.54)

        // validate that order is in the same state as after the first edit before we confirm the second edit
        orderResult = (await api.get(`/admin/orders/${order.id}`, adminHeaders))
          .data.order
        expect(orderResult.original_total).toEqual(24.2)
        expect(orderResult.total).toEqual(21.78)

        expect(orderResult.items).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: originalItem.id,
              adjustments: expect.arrayContaining([
                expect.objectContaining({
                  item_id: originalItem.id,
                  amount: 1,
                  version: 2,
                }),
              ]),
            }),
            expect.objectContaining({
              id: addedItem1.id,
              adjustments: expect.arrayContaining([
                expect.objectContaining({
                  item_id: addedItem1.id,
                  amount: 1.2,
                  version: 2,
                }),
              ]),
            }),
          ])
        )

        // 6. Confirm the second order edit
        response = await api.post(
          `/admin/order-edits/${orderChange2.order_id}/confirm`,
          {},
          adminHeaders
        )
        expect(response.status).toBe(200)

        // 7. Retrieve the final order and validate
        response = await api.get(`/admin/orders/${order.id}`, adminHeaders)
        const finalOrder = response.data.order

        // Adjustments in DB: two on added item
        expect(finalOrder.items).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: originalItem.id,
              adjustments: expect.arrayContaining([
                expect.objectContaining({
                  item_id: originalItem.id,
                  amount: 1,
                  version: 3,
                }),
              ]),
            }),
            expect.objectContaining({
              id: addedItem1.id,
              adjustments: expect.arrayContaining([
                expect.objectContaining({
                  item_id: addedItem1.id,
                  amount: 1.2,
                  version: 3,
                }),
              ]),
            }),
            expect.objectContaining({
              id: expect.any(String),
              adjustments: expect.arrayContaining([
                expect.objectContaining({
                  item_id: expect.any(String),
                  amount: 2.4,
                  version: 3,
                }),
              ]),
            }),
          ])
        )

        // Totals should match previous calculation
        expect(finalOrder.original_total).toBeCloseTo(50.6)
        expect(finalOrder.total).toBeCloseTo(45.54)
      })
      it("should update adjustments when adding then updating then removing the original item", async () => {
        // Create a new order edit
        let result = await api.post(
          "/admin/order-edits",
          {
            order_id: order.id,
            description: "Test",
          },
          adminHeaders
        )

        const orderId = result.data.order_change.order_id
        const originalItem = order.items[0]

        // allow carry over promotions flag on the edit
        const orderChangeId = result.data.order_change.id
        await api.post(
          `/admin/order-changes/${orderChangeId}`,
          {
            carry_over_promotions: true,
          },
          adminHeaders
        )

        // Add a new item
        result = (
          await api.post(
            `/admin/order-edits/${orderId}/items`,
            {
              items: [
                {
                  variant_id: productExtra.variants[0].id,
                  quantity: 1,
                },
              ],
            },
            adminHeaders
          )
        ).data.order_preview

        const addedItem = result.items.find(
          (i) => i.variant_id === productExtra.variants[0].id
        )
        expect(addedItem).toBeDefined() // item is added
        expect(result.original_total).toEqual(24.2) // ($10 + $12) + 10% tax = 22 + 2.2 = 24.2
        expect(result.total).toEqual(21.78) // ($10 + $12 - $1 - $1.2) + 10% tax = 10 + 12 - 2.2 = 19.8 + 1.98 = 21.78

        let adjustments = addedItem.adjustments
        expect(adjustments).toEqual([
          expect.objectContaining({
            item_id: addedItem.id,
            amount: 1.2,
          }),
        ])

        // Update the quantity of the newly added item by updating the action
        const actionId = addedItem.actions.find(
          (a) => a.action === "ITEM_ADD"
        )?.id

        result = (
          await api.post(
            `/admin/order-edits/${orderId}/items/${actionId}`,
            {
              quantity: 2,
            },
            adminHeaders
          )
        ).data.order_preview

        let updatedAddedItem = result.items.find((i) => i.id === addedItem.id)

        expect(result.original_total).toEqual(37.4) // $10 + $12*2 = 10+24=34 + 10% tax = 3.4 = 37.4
        expect(result.total).toEqual(33.66) // ($10 + $24 - $1 - $2.4) + 10% tax = 31.6 + 3.16 = 34.76

        adjustments = updatedAddedItem.adjustments
        expect(adjustments).toEqual([
          expect.objectContaining({
            item_id: updatedAddedItem.id,
            amount: 2.4,
          }),
        ])

        // Remove the original item by setting its quantity to 0
        result = (
          await api.post(
            `/admin/order-edits/${orderId}/items/item/${originalItem.id}`,
            {
              quantity: 0,
            },
            adminHeaders
          )
        ).data.order_preview

        // $12*2 + 10% tax = $24 + $2.4 = $26.4
        expect(result.original_total).toEqual(26.4)
        expect(result.total).toEqual(23.76) // ($24 - $2.4) + $2.16 = $21.6 + $2.16 = $23.76

        updatedAddedItem = result.items.find((i) => i.id === addedItem.id)
        adjustments = updatedAddedItem.adjustments
        expect(adjustments).toEqual([
          expect.objectContaining({
            item_id: updatedAddedItem.id,
            amount: 2.4,
          }),
        ])

        // Confirm that the original order is not updated
        const orderResult = (
          await api.get(`/admin/orders/${orderId}`, adminHeaders)
        ).data.order
        expect(orderResult.original_total).toEqual(11)
        expect(orderResult.total).toEqual(9.9)

        // Confirm the order edit
        await api.post(
          `/admin/order-edits/${orderId}/confirm`,
          {},
          adminHeaders
        )

        // Final check after confirmation
        const orderResult2 = (
          await api.get(`/admin/orders/${orderId}`, adminHeaders)
        ).data.order

        expect(orderResult2.original_total).toEqual(26.4)
        expect(orderResult2.total).toEqual(23.76)
      })
      it("should not create adjustments when adding a new item if promotion is disabled", async () => {
        let result = await api.post(
          "/admin/order-edits",
          {
            order_id: order.id,
            description: "Test",
          },
          adminHeaders
        )

        // allow carry over promotions flag on the edit
        const orderChangeId = result.data.order_change.id
        await api.post(
          `/admin/order-changes/${orderChangeId}`,
          {
            carry_over_promotions: true,
          },
          adminHeaders
        )

        const orderId = result.data.order_change.order_id

        result = (await api.get(`/admin/orders/${orderId}`, adminHeaders)).data
          .order

        expect(result.original_total).toEqual(11) // $10 + 10% tax
        expect(result.total).toEqual(9.9) // initial item 10$ and 10% discount and 10% tax

        // promotion was active before so the item has an adjustment
        // only now we disable it

        await api.post(
          `/admin/promotions/${appliedPromotion.id}`,
          {
            status: "draft",
          },
          adminHeaders
        )

        // Add item with price $12 + $1.2 in taxes
        result = (
          await api.post(
            `/admin/order-edits/${orderId}/items`,
            {
              items: [
                {
                  variant_id: productExtra.variants[0].id,
                  quantity: 1,
                },
              ],
            },
            adminHeaders
          )
        ).data.order_preview

        expect(result.total).toEqual(13.2 + 11) // since action is replace -> old adjustments are not recreated in this version
        expect(result.original_total).toEqual(13.2 + 11)

        // Confirm that the adjustment values are correct
        const adjustments = result.items[0].adjustments
        const adjustments2 = result.items[1].adjustments
        expect(adjustments).toEqual([])
        expect(adjustments2).toEqual([])

        const orderResult = (
          await api.get(`/admin/orders/${orderId}`, adminHeaders)
        ).data.order

        // confirm original order is not updated
        expect(orderResult.total).toEqual(9.9) // but adjustments of the intial version are still there despite the promotion being disabled in the meantime
        expect(orderResult.original_total).toEqual(11)

        await api.post(
          `/admin/order-edits/${orderId}/confirm`,
          {},
          adminHeaders
        )

        const orderResult2 = (
          await api.get(`/admin/orders/${orderId}`, adminHeaders)
        ).data.order

        // The promotion is disabled, so what happens is that promotions that were initially applied are removed
        expect(orderResult2.total).toEqual(24.2)
        expect(orderResult2.original_total).toEqual(24.2)
      })
}
