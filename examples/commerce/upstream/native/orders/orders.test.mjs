// Native Admin orders contract suite: the after-sales, change-record and order-edit surface that
// the parity suites under ../parity do not pin. Each slice is a byte-exact port of Medusa v2.25.6
// integration tests (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9); <slice>.ranges.json records
// the pinned line ranges and source-check.mjs in this folder re-verifies every body against the
// git objects at that commit.
//
// Market only, like the rest of native/: directories()[0] gives the Axios client at MARKET_BASE
// with the demo admin bearer and the Alice store identity. The upstream Jest setup, snapshots and
// database lifecycle are replaced by seeding through Admin and Store HTTP, which each slice module
// performs while it evaluates, reusing ./orders-seed.mjs.
//
// Run from the staged copy that examples/commerce/run.sh builds (it exports MARKET_BASE, FIXTURE
// and COMMERCE_SUBJECT=native and installs axios, expect and qs there):
//
//   node --test --test-concurrency=1 native/orders/orders.test.mjs
//
// The harness glob is native/*.test.mjs, so this subfolder needs its own invocation; run.sh is
// not modified by this wave.
import {describe} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"
import {checkout, checkoutOrder} from "./orders-seed.mjs"

const [{api, adminHeaders, storeHeaders}] = directories()

const SLICES = [
  ["claims", "claims-cases.mjs"],
  ["draft orders", "draft-orders-cases.mjs"],
  ["exchanges", "exchanges-cases.mjs"],
  ["order edits", "order-edits-cases.mjs"],
  ["order edit extras", "order-edit-extras-cases.mjs"],
  ["order edit promotions", "order-edit-promotions-cases.mjs"],
  ["refunds", "refunds-cases.mjs"],
  ["returns", "returns-cases.mjs"],
]

// Two slices the wave produced no file for.
//
// fulfillment: the four provider bodies it ported are the same rows ../../sources.json already hands
// to fulfillment/fulfillment-provider.test.mjs, so they doubled that suite instead of widening it. The
// remaining Admin fulfillment windows stay unpinned because Market cannot answer what they assert:
// order/admin/order.spec.ts 3922-3979 and 3706-3783 read items[].detail.fulfilled_quantity and
// .delivered_quantity, which no Admin order response carries, and 651-683 reads created_by off a
// secret-key Basic session. fulfillment-concurrency.spec.ts is workflow and container bound and
// fulfillment-sets-rbac.spec.ts needs createRbacRoles, which Market exposes no route for.
//
// fulfillment cancellation: order/order-totals-query.spec.ts 56-232, the cheapest candidate, drives
// query.graph and orderModule.createOrders straight off the module container with no HTTP call in any
// body, and the reservation windows at order.spec.ts 2553-3180 hit the same missing items[].detail
// fields as above. Pinning them would have meant rewriting assertions, so they are reported as a gap
// instead; the cancellation bodies parity/order does pin (1292-1466) cover POST /orders/{id}/cancel.

for (const [slice, file] of SLICES) {
  describe("native Admin orders " + slice, async () => {
    // Imported here rather than at the top of the file, because a cases module seeds Market while
    // it evaluates: a suite whose fixture cannot seed then fails on its own instead of taking the
    // whole file down at load.
    const {cases} = await import(new URL("./" + file, import.meta.url).href)
    cases({api, name: "market", adminHeaders, storeHeaders, ctx: {checkout, checkoutOrder}})
  })
}
