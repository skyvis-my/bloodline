import {it} from "node:test"
import {expect} from "expect"

// Pinned upstream bodies, sliced by ranges.json from integration-tests/http/__tests__/rbac/admin/rbac-policies.spec.ts at Medusa v2.25.6, commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9. They are byte-identical to those line ranges: no re-indent, no renamed titles
// and no added or dropped assertions. Everything above the first pinned line is locally
// authored, which is where upstream keeps the surrounding describe's fixtures.
//
// Pins all 21 rbac/admin/rbac-policies.spec.ts declarations. Nineteen bodies are pure HTTP
// against /rbac/policies and /rbac/policies/assignable. Declarations 296 and 447 additionally call
// container.resolve(Modules.RBAC) and 747 resolves Modules.USER, so those three need a JS module
// container that the native lane does not expose.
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

export function cases({api, adminHeaders, productManagerHeaders, universalReaderHeaders, productReaderHeaders, editorHeaders, policyId, productReadId, productWildcardId, customerReadId, universalReadId, wildcardPolicyId, rbacPolicyReadId}) {

        it("should create a policy", async () => {
          const response = await api.post(
            "/rbac/policies",
            {
              key: "read:products",
              resource: "product",
              operation: "read",
              name: "Read Products",
              description: "Permission to read products",
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.policy).toEqual(
            expect.objectContaining({
              id: expect.any(String),
              key: "read:products",
              resource: "product",
              operation: "read",
              name: "Read Products",
              description: "Permission to read products",
            })
          )
        })
        it("should create a policy with metadata", async () => {
          const response = await api.post(
            "/rbac/policies",
            {
              key: "write:orders",
              resource: "order",
              operation: "write",
              name: "Write Orders",
              metadata: { category: "order_management" },
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.policy).toEqual(
            expect.objectContaining({
              key: "write:orders",
              resource: "order",
              operation: "write",
              metadata: { category: "order_management" },
            })
          )
        })
        it("should list all policies", async () => {
          const response = await api.get(
            "/rbac/policies?limit=1000",
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.count).toBeGreaterThanOrEqual(3)
          expect(response.data.policies).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                key: "read:products",
                resource: "product",
                operation: "read",
              }),
              expect.objectContaining({
                key: "write:products",
                resource: "product",
                operation: "write",
              }),
              expect.objectContaining({
                key: "read:orders",
                resource: "order",
                operation: "read",
              }),
            ])
          )
        })
        it("should filter policies by resource", async () => {
          const response = await api.get(
            "/rbac/policies?resource=product",
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(6)
          expect(response.data.policies).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                key: "read:products",
                resource: "product",
              }),
              expect.objectContaining({
                key: "write:products",
                resource: "product",
              }),
            ])
          )
        })
        it("should filter policies by operation", async () => {
          const response = await api.get(
            "/rbac/policies?operation=read&limit=1000",
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.count).toBeGreaterThanOrEqual(2)
          expect(response.data.policies).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                key: "read:products",
                operation: "read",
              }),
              expect.objectContaining({
                key: "read:orders",
                operation: "read",
              }),
            ])
          )
        })
        it("should retrieve a policy by id", async () => {
          const createResponse = await api.post(
            "/rbac/policies",
            {
              key: "delete:users",
              resource: "user",
              operation: "delete",
              name: "Delete Users",
            },
            adminHeaders
          )

          const policyId = createResponse.data.policy.id

          const response = await api.get(
            `/rbac/policies/${policyId}`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.policy).toEqual(
            expect.objectContaining({
              id: policyId,
              key: "delete:users",
              resource: "user",
              operation: "delete",
              name: "Delete Users",
            })
          )
        })
        it("should update a policy", async () => {
          const createResponse = await api.post(
            "/rbac/policies",
            {
              key: "admin:system",
              resource: "system",
              operation: "admin",
              name: "System Admin",
            },
            adminHeaders
          )

          const policyId = createResponse.data.policy.id

          const response = await api.post(
            `/rbac/policies/${policyId}`,
            {
              name: "System Administrator",
              description: "Full system access",
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.policy).toEqual(
            expect.objectContaining({
              id: policyId,
              key: "admin:system",
              name: "System Administrator",
              description: "Full system access",
            })
          )
        })
        it("rejects changing the key, resource or operation", async () => {
          const { data } = await api.post(
            "/rbac/policies",
            {
              key: "report:export",
              resource: "report",
              operation: "export",
              name: "Export Reports",
            },
            adminHeaders
          )
          const policyId = data.policy.id

          for (const update of [
            { key: "report:*" },
            { resource: "*" },
            { operation: "*" },
          ]) {
            const error = await api
              .post(`/rbac/policies/${policyId}`, update, adminHeaders)
              .catch((e) => e)
            expect(error.response.status).toEqual(400)
          }

          const { data: after } = await api.get(
            `/rbac/policies/${policyId}`,
            adminHeaders
          )
          expect(after.policy).toEqual(
            expect.objectContaining({
              key: "report:export",
              resource: "report",
              operation: "export",
            })
          )
        })
        it("does not let an actor widen a policy they hold into a wildcard", async () => {
          const rbacModule = container.resolve(Modules.RBAC)
          const [productRead] = await rbacModule.listRbacPolicies({
            key: "product:read",
          })
          const [policyUpdate] = await rbacModule.listRbacPolicies({
            key: "rbac_policy:update",
          })
          const role = await rbacModule.createRbacRoles({
            name: "Policy Editor",
          })
          await rbacModule.createRbacRolePolicies([
            { role_id: role.id, policy_id: productRead.id },
            { role_id: role.id, policy_id: policyUpdate.id },
          ])
          const editorHeaders = { headers: { ...adminHeaders.headers } }
          await createAdminUser(dbConnection, editorHeaders, container, {
            email: "policy-editor@medusa.js",
            roles: [role.id],
          })

          const before = await api
            .get("/admin/customers", editorHeaders)
            .catch((e) => e.response)
          expect(before.status).toEqual(403)

          const error = await api
            .post(
              `/rbac/policies/${productRead.id}`,
              { resource: "*", operation: "*" },
              editorHeaders
            )
            .catch((e) => e)
          expect(error.response.status).toEqual(400)

          const after = await api
            .get("/admin/customers", editorHeaders)
            .catch((e) => e.response)
          expect(after.status).toEqual(403)
        })
        it("should delete a policy", async () => {
          const createResponse = await api.post(
            "/rbac/policies",
            {
              key: "test:delete",
              resource: "test",
              operation: "delete",
              name: "Test Delete",
            },
            adminHeaders
          )

          const policyId = createResponse.data.policy.id

          const deleteResponse = await api.delete(
            `/rbac/policies/${policyId}`,
            adminHeaders
          )

          expect(deleteResponse.status).toEqual(200)
          expect(deleteResponse.data).toEqual({
            id: policyId,
            object: "rbac_policy",
            deleted: true,
          })

          const listResponse = await api.get("/rbac/policies", adminHeaders)
          expect(
            listResponse.data.policies.find((p) => p.id === policyId)
          ).toBeUndefined()
        })
        it("refuses to delete a policy held by roles, naming the roles", async () => {
          const {
            data: { policy },
          } = await api.post(
            "/rbac/policies",
            { key: "gadget:read", resource: "gadget", operation: "read" },
            adminHeaders
          )

          for (const name of ["Gadget Viewer", "Gadget Auditor"]) {
            await api.post(
              "/rbac/roles",
              { name, policy_ids: [policy.id] },
              adminHeaders
            )
          }

          const error = await api
            .delete(`/rbac/policies/${policy.id}`, adminHeaders)
            .catch((e) => e)

          expect(error.response.status).toEqual(400)
          expect(error.response.data).toEqual({
            type: "not_allowed",
            message:
              "Policy gadget:read can't be deleted while roles hold it. Remove it from these roles first: Gadget Auditor, Gadget Viewer",
          })

          const { data } = await api.get(
            `/rbac/policies/${policy.id}`,
            adminHeaders
          )
          expect(data.policy.id).toEqual(policy.id)
        })
        it("deletes a policy once it is no longer held by any role", async () => {
          const {
            data: { policy },
          } = await api.post(
            "/rbac/policies",
            { key: "gizmo:read", resource: "gizmo", operation: "read" },
            adminHeaders
          )
          const {
            data: { role: detachedFrom },
          } = await api.post(
            "/rbac/roles",
            { name: "Gizmo Viewer", policy_ids: [policy.id] },
            adminHeaders
          )
          const {
            data: { role: deletedRole },
          } = await api.post(
            "/rbac/roles",
            { name: "Gizmo Auditor", policy_ids: [policy.id] },
            adminHeaders
          )

          await api.delete(
            `/rbac/roles/${detachedFrom.id}/policies/${policy.id}`,
            adminHeaders
          )
          await api.delete(`/rbac/roles/${deletedRole.id}`, adminHeaders)

          const response = await api.delete(
            `/rbac/policies/${policy.id}`,
            adminHeaders
          )
          expect(response.status).toEqual(200)

          const error = await api
            .get(`/rbac/policies/${policy.id}`, adminHeaders)
            .catch((e) => e)
          expect(error.response.status).toEqual(404)
        })
        it("refuses to delete the super admin policy, even for a super admin", async () => {
          const error = await api
            .delete(
              `/rbac/policies/${RBAC_SUPER_ADMIN_POLICY_ID}`,
              adminHeaders
            )
            .catch((e) => e)

          expect(error.response.status).toEqual(400)
          expect(error.response.data.type).toEqual("not_allowed")

          const rbacModule = container.resolve(Modules.RBAC)
          const policies = await rbacModule.listRbacPolicies({
            id: RBAC_SUPER_ADMIN_POLICY_ID,
          })
          expect(policies).toHaveLength(1)
        })
        it("returns every candidate policy for a super-admin (`*:*`)", async () => {
          const response = await api.get(
            "/rbac/policies/assignable?limit=1000",
            adminHeaders
          )

          const ids = response.data.policies.map((p: { id: string }) => p.id)
          expect(ids).toEqual(
            expect.arrayContaining([
              productReadId,
              productCreateId,
              productUpdateId,
              productDeleteId,
              customerReadId,
              customerCreateId,
              wildcardPolicyId,
            ])
          )
        })
        it("expands `resource:*` — product:* actor sees all product policies including the wildcard itself", async () => {
          const response = await api.get(
            "/rbac/policies/assignable",
            productManagerHeaders
          )

          const ids = response.data.policies.map((p: { id: string }) => p.id)
          expect(ids).toEqual(
            expect.arrayContaining([
              productReadId,
              productCreateId,
              productUpdateId,
              productDeleteId,
              productWildcardId,
              rbacPolicyReadId,
            ])
          )
          expect(ids.length).toEqual(6)
        })
        it("expands `*:op` — *:read actor sees all read policies including the wildcard itself", async () => {
          const response = await api.get(
            "/rbac/policies/assignable?limit=1000",
            universalReaderHeaders
          )

          const ids = response.data.policies.map((p: { id: string }) => p.id)
          expect(ids).toEqual(
            expect.arrayContaining([
              productReadId,
              customerReadId,
              universalReadId,
              rbacPolicyReadId,
            ])
          )
        })
        it("literal grant — product:read actor sees product:read and any policy covered by that grant", async () => {
          const response = await api.get(
            "/rbac/policies/assignable",
            productReaderHeaders
          )

          const ids = response.data.policies.map((p: { id: string }) => p.id)
          expect(ids).toEqual(
            expect.arrayContaining([productReadId, rbacPolicyReadId])
          )
          expect(ids.length).toEqual(2)
        })
        it("only a `*:*` holder can assign a literal `*:*` policy", async () => {
          // Super-admin holds *:* → can assign the wildcard policy row.
          const superAdminIds = (
            await api.get(
              `/rbac/policies/assignable?id=${wildcardPolicyId}`,
              adminHeaders
            )
          ).data.policies.map((p: { id: string }) => p.id)
          expect(superAdminIds).toContain(wildcardPolicyId)

          // Every scoped actor cannot.
          const others = await Promise.all([
            api.get(
              `/rbac/policies/assignable?id=${wildcardPolicyId}`,
              productManagerHeaders
            ),
            api.get(
              `/rbac/policies/assignable?id=${wildcardPolicyId}`,
              universalReaderHeaders
            ),
            api.get(
              `/rbac/policies/assignable?id=${wildcardPolicyId}`,
              productReaderHeaders
            ),
          ])
          for (const response of others) {
            const ids = response.data.policies.map((p: { id: string }) => p.id)
            expect(ids).not.toContain(wildcardPolicyId)
          }
        })
        it("returns empty policies via the workflow when the actor holds no roles", async () => {
          // No-roles actor can't pass the route's `rbac_policy:read` gate,
          // so we exercise the empty-actor branch by running the workflow
          // directly with their id.
          const userModule = container.resolve(Modules.USER)
          const [noRolesUser] = await userModule.listUsers({
            email: "assignable-policies-no-roles@medusa.js",
          })

          const { result } = await getAssignablePoliciesWorkflow(container).run(
            {
              input: {
                actor_id: noRolesUser.id,
                actor: "user",
              },
            }
          )

          expect(result.policies).toEqual([])
          expect(result.count).toEqual(0)
        })
        it("applies the `id` filter when forwarded", async () => {
          const response = await api.get(
            `/rbac/policies/assignable?id=${productReadId}`,
            adminHeaders
          )

          const ids = response.data.policies.map((p: { id: string }) => p.id)
          expect(ids).toEqual([productReadId])
          expect(response.data.count).toEqual(1)
        })
        it("paginates the assignable subset, not the raw rbac_policy set", async () => {
          // product:* actor is assignable exactly 6 policies:
          //   product:read/create/update/delete, product:* (self),
          //   rbac_policy:read.
          // Asking for limit=2 must return 2 rows (a full page), and the next
          // page (offset=2, limit=2) must return the remaining 2 — proving
          // filtering happens before pagination. count must reflect the total
          // assignable, not the page size.
          const firstPage = await api.get(
            "/rbac/policies/assignable?limit=2&offset=0&order=id",
            productManagerHeaders
          )

          expect(firstPage.data.policies).toHaveLength(2)
          expect(firstPage.data.count).toEqual(6)

          const secondPage = await api.get(
            "/rbac/policies/assignable?limit=2&offset=2&order=id",
            productManagerHeaders
          )

          expect(secondPage.data.policies).toHaveLength(2)
          expect(secondPage.data.count).toEqual(6)

          const thirdPage = await api.get(
            "/rbac/policies/assignable?limit=2&offset=4&order=id",
            productManagerHeaders
          )

          expect(thirdPage.data.policies).toHaveLength(2)
          expect(thirdPage.data.count).toEqual(6)

          // No overlap between the pages
          const firstIds = firstPage.data.policies.map(
            (p: { id: string }) => p.id
          )
          const secondIds = secondPage.data.policies.map(
            (p: { id: string }) => p.id
          )
          const thirdIds = thirdPage.data.policies.map(
            (p: { id: string }) => p.id
          )
          expect(firstIds).not.toEqual(
            expect.arrayContaining(secondIds as string[])
          )
          expect(firstIds).not.toEqual(
            expect.arrayContaining(thirdIds as string[])
          )
          expect(secondIds).not.toEqual(
            expect.arrayContaining(thirdIds as string[])
          )

          // Union covers exactly the assignable set.
          expect(new Set([...firstIds, ...secondIds, ...thirdIds])).toEqual(
            new Set([
              productReadId,
              productCreateId,
              productUpdateId,
              productDeleteId,
              productWildcardId,
              rbacPolicyReadId,
            ])
          )
        })
}
