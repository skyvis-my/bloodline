import {it} from "node:test"
import {expect} from "expect"

// Pinned upstream bodies, sliced by ranges.json from integration-tests/http/__tests__/rbac/admin/rbac-authorize.spec.ts at Medusa v2.25.6, commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9. They are byte-identical to those line ranges: no re-indent, no renamed titles
// and no added or dropped assertions. Everything above the first pinned line is locally
// authored, which is where upstream keeps the surrounding describe's fixtures.
//
// Pins the 6 rbac/admin/rbac-authorize.spec.ts "scope matching" declarations (307-343), the one
// group in that spec whose only dependency is GET /rbac/me/permissions?scope=&scope_id=. The other
// three describes stay unpinned: 155-231 need a product or customer route guarded by product:read,
// 254-295 need api-key actor resolution through container.resolve(Modules.API_KEY), 225 asserts 401
// where the example answers 403, and 387-460 drive the authorize() middleware directly with jest.fn().
//
// BLOCKED, NOT RED-YET-GREEN. The native example registers no rbac module: GET /rbac/policies and
// GET /rbac/me/permissions both answer 404 on the running server, and GET /admin/modules lists 20
// keys with no "rbac" entry. No body below can produce a live allow/deny pair today. check.mjs
// prints these as "candidate bodies verified" and they add nothing to the lane parity table;
// registering them in confirmed.txt would claim behavioral parity the app cannot demonstrate.
//
// The names below are the free variables of the pinned bodies. They bind to the seats that
// native/admin/lane-rbac-admin/00_policy_map.sql seeds, but no seat can carry a grant for a
// route the app does not serve, so these bindings are staged rather than offered as a
// passing configuration.

export function cases({api, unscopedReaderHeaders, scopedReaderHeaders, noRolesHeaders}) {

  // Ported verbatim from the surrounding describe in the spec (lines 298-305). Upstream keeps
  // it beside the declarations; it is setup, not a pinned body.
  const permissionsFor = async (headers, scope) => {
    const query = scope ? `?scope=${scope.type}&scope_id=${scope.id}` : ""
    const response = await api.get(`/rbac/me/permissions${query}`, headers)

    expect(response.status).toEqual(200)
    return response.data.permissions
  }

  const SCOPE = { type: "organization", id: "org_1" }
  const OTHER_SCOPE = { type: "organization", id: "org_2" }

      it("matches an unscoped assignment when the request carries no scope", async () => {
        expect(await permissionsFor(unscopedReaderHeaders)).toContain(
          "product:read"
        )
      })
      it("matches an unscoped assignment within any scope", async () => {
        expect(await permissionsFor(unscopedReaderHeaders, SCOPE)).toContain(
          "product:read"
        )
        expect(
          await permissionsFor(unscopedReaderHeaders, OTHER_SCOPE)
        ).toContain("product:read")
      })
      it("matches a scoped assignment within its own scope", async () => {
        expect(await permissionsFor(scopedReaderHeaders, SCOPE)).toContain(
          "product:read"
        )
      })
      it("does not match a scoped assignment within a different scope", async () => {
        expect(await permissionsFor(scopedReaderHeaders, OTHER_SCOPE)).toEqual(
          []
        )
      })
      it("does not match a scoped assignment when the request carries no scope", async () => {
        // The strict behavior: with no scope resolved, only unscoped
        // assignments are considered.
        expect(await permissionsFor(scopedReaderHeaders)).toEqual([])
      })
      it("returns no permissions for an actor with no assignments, in or out of a scope", async () => {
        expect(await permissionsFor(noRolesHeaders)).toEqual([])
        expect(await permissionsFor(noRolesHeaders, SCOPE)).toEqual([])
      })
}
