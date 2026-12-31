import {it} from "node:test"
import {expect} from "expect"

// Pinned upstream bodies, sliced by ranges.json from integration-tests/http/__tests__/rbac/admin/rbac-me-permissions.spec.ts at Medusa v2.25.6, commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9. They are byte-identical to those line ranges: no re-indent, no renamed titles
// and no added or dropped assertions. Everything above the first pinned line is locally
// authored, which is where upstream keeps the surrounding describe's fixtures.
//
// Pins all 14 rbac/admin/rbac-me-permissions.spec.ts declarations. Eleven bodies depend only on
// GET /rbac/me/permissions. Declarations 322, 338 and 362 also drive rbacModule role and policy
// writes, and 362 needs a second role-carrying header pair the example cannot mint.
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

export function cases({api, adminHeaders, productManagerHeaders, universalReaderHeaders, productReaderHeaders, allOperationsHeaders, noRolesUserHeaders}) {

      it("returns the full universe for a super-admin (`*:*`)", async () => {
        const response = await api.get("/rbac/me/permissions", adminHeaders)

        expect(response.status).toEqual(200)
        // Super-admin should receive every concrete permission seeded above.
        expect(response.data.permissions).toEqual(
          expect.arrayContaining([
            "*:*",
            "product:read",
            "product:create",
            "product:update",
            "customer:read",
            "customer:create",
          ])
        )
      })
      it("returns `*:*` only to super admins, and no partial wildcards", async () => {
        const superAdmin = await api.get("/rbac/me/permissions", adminHeaders)

        expect(
          superAdmin.data.permissions.filter((entry) => entry.includes("*"))
        ).toEqual(["*:*"])

        for (const headers of [
          productManagerHeaders,
          universalReaderHeaders,
          productReaderHeaders,
          allOperationsHeaders,
        ]) {
          const response = await api.get("/rbac/me/permissions", headers)
          for (const entry of response.data.permissions) {
            expect(entry).not.toContain("*")
          }
        }
      })
      it("returns sorted output for deterministic ordering", async () => {
        const response = await api.get("/rbac/me/permissions", adminHeaders)

        const sorted = [...response.data.permissions].sort()
        expect(response.data.permissions).toEqual(sorted)
      })
      it("expands `resource:*` to all ops on that resource only", async () => {
        const response = await api.get(
          "/rbac/me/permissions",
          productManagerHeaders
        )

        expect(response.status).toEqual(200)
        // product:* should cover every product:op in the universe.
        expect(response.data.permissions).toEqual(
          expect.arrayContaining([
            "product:read",
            "product:create",
            "product:update",
          ])
        )
        // ...but never reach into a different resource.
        expect(response.data.permissions).not.toContain("customer:read")
        expect(response.data.permissions).not.toContain("customer:create")
      })
      it("expands `*:op` to that op on every resource in the universe", async () => {
        const response = await api.get(
          "/rbac/me/permissions",
          universalReaderHeaders
        )

        expect(response.status).toEqual(200)
        // *:read should grant read on each resource that has a read entry.
        expect(response.data.permissions).toEqual(
          expect.arrayContaining(["product:read", "customer:read"])
        )
        // ...and nothing else.
        expect(response.data.permissions).not.toContain("product:create")
        expect(response.data.permissions).not.toContain("customer:create")
      })
      it("returns only the literal grant for an exact-match holder", async () => {
        const response = await api.get(
          "/rbac/me/permissions",
          productReaderHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.permissions).toEqual(["product:read"])
      })
      it("returns the actor's assigned roles", async () => {
        const response = await api.get(
          "/rbac/me/permissions",
          productReaderHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.roles).toEqual([
          { id: expect.stringMatching(/^role_/), name: "Product Reader" },
        ])
      })
      it("returns an empty array when the actor has no roles", async () => {
        const response = await api.get(
          "/rbac/me/permissions",
          noRolesUserHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.permissions).toEqual([])
        expect(response.data.roles).toEqual([])
        expect(response.data.covered_roles).toEqual([])
      })
      it("covers roles whose grants the actor's permissions encompass, without assignment", async () => {
        // The super-admin (`*:*`) is not assigned any of the roles created in
        // setup, but their permissions encompass all of them.
        const response = await api.get("/rbac/me/permissions", adminHeaders)

        expect(response.status).toEqual(200)
        expect(response.data.covered_roles).toEqual(
          expect.arrayContaining([
            "Product Manager",
            "Product Reader",
            "Universal Reader",
          ])
        )
      })
      it("always covers the actor's own assigned roles, and no partial supersets", async () => {
        const response = await api.get(
          "/rbac/me/permissions",
          productReaderHeaders
        )

        expect(response.status).toEqual(200)
        // Assigned role is covered by definition.
        expect(response.data.covered_roles).toContain("Product Reader")
        // product:read alone covers neither product:* nor *:read roles.
        expect(response.data.covered_roles).not.toContain("Product Manager")
        expect(response.data.covered_roles).not.toContain("Universal Reader")
      })
      it("covers the super admin role only for `*:*` holders", async () => {
        const superAdmin = await api.get("/rbac/me/permissions", adminHeaders)
        expect(superAdmin.data.covered_roles).toContain("Super Admin")

        const allOperations = await api.get(
          "/rbac/me/permissions",
          allOperationsHeaders
        )
        expect(allOperations.data.permissions).not.toContain("*:*")
        expect(allOperations.data.covered_roles).not.toContain("Super Admin")
      })
}
