import {it} from "node:test"
import {expect} from "expect"

// Lane p19_workflow / admin, replayed against the native subject. These bodies are the pinned
// upstream text of workflow-engine/admin/manage.spec.ts at Medusa v2.25.6 (commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9), sliced verbatim from ./ranges.json: no re-indent, no
// renamed or extra assertion. ../../check.mjs re-reads the same ranges from the commit in
// ../../sources.json, and ../../../native/workflow-admin/manage-cases.mjs holds the whole of the
// spec's four declarations, proved by its ./source-check.mjs.
//
// The seam is the argument list, and nothing else. post and list are manage.spec.ts:25-37
// re-declared by the runner so the assertions below read the routes on exactly the upstream paths
// and query spelling. engine is IWorkflowEngineService, which upstream resolves from the module
// container (line 42) after registering two createWorkflow flows in beforeEach (lines 59-69); no
// HTTP client can reach either, so the runner passes an object with a run(name, {transactionId})
// method that files the Admin run mutation instead, and the flow names in the bodies are
// identifiers it translates rather than workflows this server registers. The fourth declaration,
// "retries failed compensations" (101-115), is the one body here that cannot be answered: it arms
// a canRevert flag the container-owned step reads and needs an execution the engine reached through
// a failed compensation, which no order-review action produces. It is pinned in
// ../../../native/workflow-admin/manage-cases.mjs and handed off rather than softened here.

export function cases({engine, post, list}) {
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
    it("rejects a status that does not exist", async () => {
      const { response } = await list("status=nope").catch((e) => e)
      expect(response.status).toEqual(400)
    })
}
