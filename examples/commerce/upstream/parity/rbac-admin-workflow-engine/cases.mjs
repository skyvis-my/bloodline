import {it} from "node:test"
import {expect} from "expect"

// Pinned upstream bodies from integration-tests/http/__tests__/workflow-engine/admin/rbac.spec.ts
// at Medusa v2.25.6, commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9: lines 96-98, 100-102 and
// 104-106, then lines 86-92, sliced by ranges.json. They are byte-identical to those line ranges.
// The `it.each` block is ordered last on purpose: the verifier locates the pinned region with
// /^ +it\("/m, so a block that opens with `it.each(` cannot be the first one in the file. Upstream
// keeps one declaration per `it.each` call too, so the ledger count is unchanged.
//
// The names below are the free variables of those bodies, copied from the surrounding describe in
// the spec. Upstream mints a JWT per role with createAdminUser; the native server has no
// user-creation endpoint, so run.test.mjs binds readerHeaders to the subject seated with
// `workflow_execution:read` alone, allOperationsHeaders to the subject seated with every operation
// on every governed resource but never `*:*`, and adminHeaders to the Super Admin.
export function cases({api, adminHeaders, readerHeaders, allOperationsHeaders}) {
  const statusOf = (request) =>
    request
      .then((response) => response.status)
      .catch((error) => error.response.status)

  const run = (headers) =>
    api.post("/admin/workflows-executions/nope/run", {}, headers)

  const paths = [
    "/admin/workflows-executions/nope/cancel",
    "/admin/workflows-executions/nope/compensation/retry",
  ]
      it("forbids a role holding workflow_execution:read", async () => {
        expect(await statusOf(run(readerHeaders))).toEqual(403)
      })
      it("forbids a role holding every operation wildcard but not `*:*`", async () => {
        expect(await statusOf(run(allOperationsHeaders))).toEqual(403)
      })
      it("lets a super admin past the policy check", async () => {
        expect(await statusOf(run(adminHeaders))).not.toEqual(403)
      })
      it.each(paths)("forbids a read-only role on %s", async (path) => {
        const body = { transaction_id: "trx" }
        expect(await statusOf(api.post(path, body, readerHeaders))).toEqual(403)
        expect(
          await statusOf(api.post(path, body, allOperationsHeaders))
        ).not.toEqual(403)
      })
}
