import {it} from "node:test"
import {expect} from "expect"

// Slice manage: the workflow-engine Admin management contract, pinned verbatim from upstream
// Medusa v2 099ee0f integration-tests/http/__tests__/workflow-engine/admin/manage.spec.ts
// lines 72-92, 94-99, 101-115 and 117-120 (verified by ./source-check.mjs against the commit in
// ../../sources.json). These four bodies are the whole of the lane's manage.spec.ts declarations:
// a waiting execution cancels into an acknowledgement, an unknown transaction answers 404, a failed
// execution refuses cancel with 400 and reaches compensated through compensation/retry, and an
// unlisted status filter is refused outright.
//
// The runner supplies the three helpers the bodies close over, taken unchanged from
// manage.spec.ts:25-37: post files {transaction_id} at /admin/workflows-executions/<path> and list
// reads the listing with fields=%2Bstatus,%2Bfinished_at. engine is IWorkflowEngineService.
//
// canRevert is the one fixture seam. Upstream arms it in the case body so the revertible step
// registered in beforeEach (manage.spec.ts:45-53) stops throwing. An HTTP suite cannot reach that
// closure, so ../native/workflow-admin/manage.test.mjs registers the same step gated on the first
// compensation/retry request leaving the client instead, which is the same ordering the original
// relies on: cancel before the retry, compensated only after it. The assignment below is therefore
// inert here and no assertion in these four bodies depends on it.
export function cases({api,adminHeaders,engine,post,list,canRevert}) {
    it("cancels a waiting execution", async () => {
      await engine.run("manage-waiting", { transactionId: "trx" })
      const [waiting] = await list("status=waiting")
      expect(waiting).toEqual(
        expect.objectContaining({ status: "waiting", finished_at: null })
      )

      const { data } = await post("manage-waiting/cancel", "trx")
      expect(data.acknowledgement.hasFailed).toBe(false)

      const [cancelled] = await list("status[]=cancelled&status[]=failed")
      expect(cancelled).toEqual(
        expect.objectContaining({
          id: waiting.id,
          state: "reverted",
          status: "cancelled",
          finished_at: expect.any(String),
        })
      )
      expect(await list("status=waiting")).toEqual([])
    })
    it("responds with 404 when there is nothing to cancel", async () => {
      const { response } = await post("manage-waiting/cancel", "nope").catch(
        (e) => e
      )
      expect(response.status).toEqual(404)
    })
    it("retries failed compensations", async () => {
      await engine.run("manage-failing", {
        transactionId: "trx",
        throwOnError: false,
      })
      expect(await list("status=failed")).toHaveLength(1)

      const cancel = await post("manage-failing/cancel", "trx").catch((e) => e)
      expect(cancel.response.status).toEqual(400)

      canRevert = true
      const { data } = await post("manage-failing/compensation/retry", "trx")
      expect(data.acknowledgement.hasFailed).toBe(false)
      expect(await list("status=compensated")).toHaveLength(1)
    })
    it("rejects a status that does not exist", async () => {
      const { response } = await list("status=nope").catch((e) => e)
      expect(response.status).toEqual(400)
    })
}
