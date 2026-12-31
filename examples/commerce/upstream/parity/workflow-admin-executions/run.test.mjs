import {describe,before,after} from "node:test"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {orderCheckout} from "../order-read/checkout.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// Lane p19_workflow / admin, native subject only. ./cases.mjs holds the pinned bodies; this file is
// the whole seam, and it is where the two things an HTTP replay cannot carry are supplied.
//
// The reference Medusa server is not driven here. manage.spec.ts builds its executions by resolving
// IWorkflowEngineService from the module container (line 42) and registering the manage-waiting and
// manage-failing flows in beforeEach (lines 59-69), and it mounts no order-review flow that a client
// could run instead, so the reference side of this lane is a container-owning suite the lead owns.
// Under COMMERCE_SUBJECT=native, directories() yields the native server alone.
//
// engine.run files POST /admin/workflows-executions/order-review/run instead: order-review is the only
// flow this example registers, so the upstream flow names in the bodies are read as identifiers to
// translate and the assertions are left to judge the shape the run route answers. It needs a real
// placed order because shop.wf_action loads it under a row lock and refuses a review whose order is
// missing or drafted (../native/admin/ops/51_wfwrite.sql:98-100), so the checkout is the one the order
// lanes share. Nothing here moves money: a review only writes public.workflow_execution rows.
//
// Transaction ids get a per-run suffix in both engine.run and post, applied identically so the two
// spellings still name the same execution. The engine refuses a run whose transaction_id already
// exists in any state (../native/admin/ops/51_wfwrite.sql:102-110), and the spec's literal "trx" would
// otherwise collide with the previous run of this suite; an unknown id stays unknown, so the 404 body
// keeps its meaning. before() cancels any review left open by an interrupted run, because a stale open
// review on the order would block the fresh one, and the last assertion of the first body reads the
// whole waiting list for the tenant.
const nonce = randomUUID().slice(0, 8)
const named = transactionId => `${transactionId}_${nonce}`
const open = []
let orderId

for (const store of directories()) {
  if (store.name !== "market") continue
  const {api, adminHeaders} = store

  // manage.spec.ts:25-37, unchanged apart from the transaction id mapping described above.
  const post = (path, transactionId) =>
    api.post(
      `/admin/workflows-executions/order-review/${path.split("/").slice(1).join("/")}`,
        { transaction_id: named(transactionId) },
        adminHeaders
    )
  const list = async (query) =>
    (
      await api.get(
        `/admin/workflows-executions?fields=%2Bstatus,%2Bfinished_at&${query}`,
        adminHeaders
      )
    ).data.workflow_executions

  const engine = {
    async run(_name, {transactionId}) {
      const response = await api.post("/admin/workflows-executions/order-review/run",
        {transaction_id: named(transactionId), input: {order_id: orderId}}, adminHeaders)
      open.push(named(transactionId))
      return response.data.workflow_execution
    },
  }

  describe(store.name + " Admin workflow executions", () => {
    before(async () => {
      for (const entry of await list("status=waiting").catch(() => [])) {
        await api.post("/admin/workflows-executions/order-review/cancel",
          {transaction_id: entry.transaction_id}, adminHeaders).catch(() => {})
      }
      const {detail} = await orderCheckout({api, adminHeaders, storeHeaders: {headers: {}}})
      orderId = (await detail()).order.id
    })

    after(async () => {
      for (const transactionId of open.splice(0)) {
        await api.post("/admin/workflows-executions/order-review/cancel",
          {transaction_id: transactionId}, adminHeaders).catch(() => {})
      }
    })

    cases({engine, post, list})
  })
}
