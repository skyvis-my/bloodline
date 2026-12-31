import {it} from "node:test"
import {expect} from "expect"
import {directories} from "../../currency/currency-fixture.mjs"
import {checkoutOrder} from "./orders-seed.mjs"

// Slice order-edit-extras: the order-change record surface that no parity suite pins.
//
// Pinned from integration-tests/http/__tests__/order-changes/order-changes.spec.ts, lines 26-51
// and 53-83, at Medusa v2.25.6 (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9). Both bodies
// need only api, adminHeaders and one checked-out order, and Market routes
// POST /admin/order-changes/{id} (operations.blood OrderActionsApply, listed as Present in
// examples/commerce/guides/COVERAGE.md), so whether internal_note is stored, and whether an
// explicit null clears it, is a real contract question rather than a stub.
//
// Left out rather than rewritten, each with the blocker named:
// - order/admin/rbac.spec.ts 54-64: the guard expects an admin user whose role holds only
//   order:read and order:update, created with rbacModule.createRbacRoles and
//   createRbacRolePolicies. Market exposes no /admin/rbac routes, so no HTTP request produces the
//   403 this body asserts.
// - order-edits/order-edit-tax-data.spec.ts 105-214: the order is minted with
//   container.resolve(Modules.ORDER).createOrders, bypassing the cart, and the assertions demand
//   tax lines carrying data from a bespoke tp_tax-data-provider_data-provider that this example
//   does not register.
// - order-edits/order-edit-translation.spec.ts 386-429, 431-476, 479-521, 523-565, 567-601 and
//   603-641: those six bodies share a beforeAll spanning lines 41-336 that seeds a four-country
//   tax structure, supported store locales and variant translations through
//   appContainer.resolve(Modules.TAX), Modules.TRANSLATION and Modules.STORE, plus a
//   createOrderFromCart(locale) helper that checks out a cart carrying an order locale. Market
//   reproduces the store-locale half over HTTP, as parity/locale does, but an order locale on the
//   edit path is unverified here, so that group belongs in a follow-up suite with its own run.
//
// The fixture seeds one order over HTTP at module load, the way the other slices in this folder
// do, and fills a holder so the bodies below keep their original order.id reads.

const [{api, adminHeaders, storeHeaders}] = directories()
const order = {}

const seeded = await checkoutOrder({api, adminHeaders, storeHeaders}).catch(() => null)
Object.assign(order, seeded?.order ?? {})

export function cases({api, name, adminHeaders, storeHeaders, ctx}) {
      it("should accept and persist internal_note on an order change", async () => {
        const result = await api.post(
          "/admin/order-edits",
          {
            order_id: order.id,
            description: "Test order edit",
          },
          adminHeaders
        )

        const orderChangeId = result.data.order_change.id

        const updateResult = await api.post(
          `/admin/order-changes/${orderChangeId}`,
          {
            internal_note: "Test internal note",
          },
          adminHeaders
        )

        expect(updateResult.status).toEqual(200)
        expect(updateResult.data.order_change).toBeDefined()
        expect(updateResult.data.order_change.internal_note).toEqual(
          "Test internal note"
        )
      })
      it("should accept null internal_note (clearing the note)", async () => {
        const result = await api.post(
          "/admin/order-edits",
          {
            order_id: order.id,
            description: "Test order edit",
          },
          adminHeaders
        )

        const orderChangeId = result.data.order_change.id

        await api.post(
          `/admin/order-changes/${orderChangeId}`,
          {
            internal_note: "Temp note",
          },
          adminHeaders
        )

        const updateResult = await api.post(
          `/admin/order-changes/${orderChangeId}`,
          {
            internal_note: null,
          },
          adminHeaders
        )

        expect(updateResult.status).toEqual(200)
        expect(updateResult.data.order_change.internal_note).toBeNull()
      })
}
