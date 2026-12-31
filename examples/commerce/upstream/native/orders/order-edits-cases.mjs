import {it} from "node:test"
import {expect} from "expect"
import {randomUUID} from "node:crypto"
import {directories} from "../../currency/currency-fixture.mjs"
import {checkoutOrder} from "./orders-seed.mjs"

// Slice order-edits: the Admin order-edit item and shipping-method surface that no parity suite
// pins, from integration-tests/http/__tests__/order-edits/order-edits.spec.ts at Medusa v2.25.6
// (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9). Lines 380-1541 of that spec hold ten bodies;
// one is ported unchanged and nine are recorded below with the blocker each carries.
//
// Skipped, with the reason:
// - order-edits.spec.ts 381-577 (Full flow test): every expectation is an amount minted by
//   upstream's createOrderSeeder - a 2x25 line plus a manual shipping option of 10 - and the edit
//   totals (86.4, 111.4, 126.4, 36.4) add a 10 % tax line that the beforeAll files through
//   container.resolve(Modules.TAX) and the remote link. Market quotes freight and tax from the
//   compiled tenant store setting instead (admin/configuration/config.blood `store.delivery`,
//   `store.tax_bps`) and reports amounts in minor units, so no HTTP seed reproduces 60 as the
//   original total, and `tax_lines[0].tax_rate_id`/`rate: 10` and `confirmed_by` containing
//   "user_" have no Market equivalent to compare against. Reads multiply by 100 for the minor
//   units the storefront reports (native/admin/orders/61_owner.sql:415), so 60 is 6000 here.
// - order-edits.spec.ts 931-1022, 1024-1077, 1079-1128 (Order Edit Inventory): all three spend an
//   `inventoryOrder` that the describe's beforeEach (649-929) mints with
//   `container.resolve(Modules.ORDER).createOrders({...})`, handing the lines their "L shirt" and
//   "M shirt" subtitles and the order a 10-amount shipping method without a cart. Market creates
//   orders through checkout only, and the bodies select lines by `subtitle` and compare reservation
//   rows keyed on the inventory links that beforeEach draws with
//   container.resolve(ContainerRegistrationKeys.REMOTE_LINK), so no HTTP seed reaches these
//   assertions. 1024-1077 also expects the quantity 2 "L shirt" line that 931-1022 confirms, so it
//   cannot run on its own.
// - order-edits.spec.ts 1130-1192: the body declares
//   `const editItemQuantity = async (quantity: number) => {...}`, a TypeScript annotation that
//   cannot survive a byte-exact JS copy, and its assertions sit on the reservation rows the same
//   beforeEach links.
// - order-edits.spec.ts 1196-1265: it compares the checked-in freight line with
//   `expect.objectContaining({amount: 10})`, the price of upstream's manual option. Market copies
//   the tenant store delivery rate onto the order (admin/cart/workflow.blood:32,
//   admin/configuration/resources.blood:43-46) and keeps amounts in minor units
//   (native/admin/edits/order_actions.blood:86-96 files an option at 400 and reads back 400), so
//   the 10 leg cannot hold without changing the assertion; the custom_amount leg and the
//   `/admin/orders/{id}/changes` expectations go with it.
// - order-edits.spec.ts 1267-1330: after the DELETE it reads the order module directly with
//   `container.resolve(Modules.ORDER)` and `orderModule.listOrderShippingMethods({}, {})`, which no
//   Admin route reproduces.
// - order-edits.spec.ts 1332-1405: subscribes through `container.resolve(Modules.EVENT_BUS)` and
//   asserts `requestedSubscriber.mock.calls` off `jest.fn()`, so the event half has no node:test
//   equivalent and the no_notification expectations would be only half the contract.
// - order-edits.spec.ts 1460-1539: completes a cart with a bare `storeHeaders` request and no
//   quote, `If-Match` or `Idempotency-Key`, which Market requires before payment collections and
//   completion, and it asserts a freight-free `shippingAddressData` cart from a region whose
//   payment collection state comes from createOrderSeeder's manual option.
//
// Deviations Market needs for the ported body:
// - `ProductStatus.PUBLISHED` is a @medusajs/utils import upstream; the helper region carries the
//   one member the body reads, spelled the way the route expects.
// - `shippingProfile` comes from beforeAll in the spec. There is no runner hook between the pinned
//   bodies, so the profile is filed once at import time through POST /admin/shipping-profiles,
//   which Market accepts as `{name, type, metadata}` only
//   (admin/migrations/99/99_shipping_profiles.sql:28-42) and gives a server-side id. The name is
//   unique among live profiles, so it carries a random suffix instead of a fixed fixture name.
// - The body spends `order` from createOrderSeeder. It gets its own checked-out order here rather
//   than the shared `ctx.order`, because the suite mutates that one (it removes the only line and
//   confirms the edit) and the earlier slices in the same run leave it in whatever state they
//   reached. Market keys an order line by product id, so `order.items[0].id` is the id the
//   `/items/item/{child}` route matches.
// - Nothing here injects an Idempotency-Key, an If-Match version or a quote step: the ported body
//   only reaches Admin routes, and the quote, payment and delivery steps sit behind the import-time
//   seed in orders-seed.mjs.
// - What the body asks Market to prove: native/admin/edits/30_orders.sql:414-424 files an added
//   edit line with `variant_id` read off the published variant and `requires_shipping := true`, and
//   the confirmation loop skips a line whose action details carry `removed: true`, which is what a
//   quantity 0 update writes. The open question is whether GET /admin/orders/{id} still reports
//   `requires_shipping` on the item: the order-item projection in
//   native/admin/orders/61_owner.sql:379-381 lists id, product_id, variant_id, title, subtitle,
//   quantity, unit_price, discount and metadata, so the field may read back absent. That
//   objectContaining miss is the contract the body is here to record, so the assertion stays pinned.
const [{api: seedApi, adminHeaders: seedAdminHeaders, storeHeaders: seedStoreHeaders}] = directories()

// The shipping profile the ported product hangs off. Market names profiles after nothing the
// caller picks, so a fresh process files a fresh one and the body reads `shippingProfile.id`.
const shippingProfile = (await seedApi
  .post("/admin/shipping-profiles",
    {name: "order-edits-" + randomUUID().slice(0, 8), type: "default"}, seedAdminHeaders)
).data.shipping_profile

// One line, one product: the body removes the checked-in item and adds a Shirt, then expects the
// confirmed order to carry only the new line.
const {order: seededOrder} = await checkoutOrder({
  api: seedApi, adminHeaders: seedAdminHeaders, storeHeaders: seedStoreHeaders,
})

const ProductStatus = {PUBLISHED: "published"}

export function cases({api, name, adminHeaders, storeHeaders, ctx}) {
  const order = seededOrder
      it("should require shipping for a new item without managed inventory whose product has a shipping profile", async () => {
        const product = (
          await api.post(
            "/admin/products",
            {
              title: "Shirt",
              status: ProductStatus.PUBLISHED,
              options: [{ title: "size", values: ["S"] }],
              shipping_profile_id: shippingProfile.id,
              variants: [
                {
                  title: "S",
                  manage_inventory: false,
                  options: { size: "S" },
                  prices: [{ currency_code: "usd", amount: 10 }],
                },
              ],
            },
            adminHeaders
          )
        ).data.product

        await api.post(
          "/admin/order-edits",
          { order_id: order.id, description: "Test" },
          adminHeaders
        )

        await api.post(
          `/admin/order-edits/${order.id}/items`,
          {
            items: [
              { variant_id: product.variants[0].id, quantity: 1 },
            ],
          },
          adminHeaders
        )

        await api.post(
          `/admin/order-edits/${order.id}/items/item/${order.items[0].id}`,
          { quantity: 0 },
          adminHeaders
        )

        await api.post(`/admin/order-edits/${order.id}/request`, {}, adminHeaders)
        await api.post(`/admin/order-edits/${order.id}/confirm`, {}, adminHeaders)

        const updatedOrder = (
          await api.get(
            `/admin/orders/${order.id}?fields=*items`,
            adminHeaders
          )
        ).data.order

        expect(updatedOrder.items).toEqual([
          expect.objectContaining({
            variant_id: product.variants[0].id,
            requires_shipping: true,
          }),
        ])
      })
}
