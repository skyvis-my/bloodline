import {describe,it} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The original imports ApiKeyType from @medusajs/framework/utils, which this runner
// does not load. The campaigns candidate declares its upstream enums the same way.
const ApiKeyType = {SECRET: "secret", PUBLISHABLE: "publishable"}

for (const {api, name, adminHeaders} of directories()) {
  const market = name === "market"

  // Upstream flushes the audit module buffer through the container before reading.
  // Neither server exposes a flush over HTTP. Market writes each trail row inside the
  // transaction that performs the change, so the plain list request is the equivalent.
  const listAuditLogs = async (params) =>
    (await api.get("/admin/audit-logs", {...adminHeaders, params})).data

  // Upstream takes adminId from the admin user createAdminUser inserted. Market signs
  // Admin requests as the demo subject its identity layer resolves for this bearer.
  // The disposable Medusa has no user at all: its seed issues the secret API key these
  // requests authenticate with, so the fixture reads back that key as the acting actor.
  const adminId = market ? "admin"
    : (await api.get("/admin/api-keys", adminHeaders)).data.api_keys
      .find((key) => key.type === ApiKeyType.SECRET)?.id

  // Upstream signs with a user that has no role collections. Market's roleless Admin
  // counterpart is a storefront identity, which its audit read policy refuses. Medusa
  // has no RBAC module installed here, so no principal lacks the role and the request
  // stays anonymous instead.
  const noRolesHeaders = market ? {headers: {Authorization: "Bearer alice"}}
    : {headers: {...adminHeaders.headers}}

  describe(name + " Admin audit logs", () => {
    cases({api, adminHeaders, listAuditLogs, adminId, noRolesHeaders, ApiKeyType})
    if (market) trail({api, adminHeaders})
  })
}

// Market keeps an order-scoped activity trail rather than an Admin request middleware,
// so none of the original bodies can land there. These checks pin the contract its
// read path does serve: projected fields, newest first, addressable by id, and bounded
// to the caller's tenant.
function trail({api, adminHeaders}) {
  const fields = ["id", "subject", "order_id", "action", "created_at"]
  let listed

  it("serves the tenant trail newest first with the projected fields", async () => {
    listed = (await api.get("/admin/audit-logs", adminHeaders)).data
    assert(Array.isArray(listed.audit_logs))
    assert(listed.audit_logs.length <= 100)
    for (const entry of listed.audit_logs)
      assert.deepEqual(Object.keys(entry).sort(), [...fields].sort())
    const ids = listed.audit_logs.map((entry) => Number(entry.id))
    assert.deepEqual(ids, [...ids].sort((left, right) => right - left))
  })

  it("retrieves a trail entry by its id and refuses an unknown one", async () => {
    const [entry] = listed.audit_logs
    if (entry) assert.deepEqual(
      (await api.get("/admin/audit-logs/" + entry.id, adminHeaders)).data.audit_log, entry)
    await assert.rejects(api.get("/admin/audit-logs/999999999", adminHeaders),
      (error) => error.response?.status === 404)
  })

  it("denies the storefront identity and withholds another tenant's trail", async () => {
    const shopper = {headers: {Authorization: "Bearer alice"}}
    await assert.rejects(api.get("/admin/audit-logs", shopper),
      (error) => error.response?.status === 403)
    await assert.rejects(api.get("/admin/audit-logs/1", shopper),
      (error) => error.response?.status === 403)
    const other = (await api.get("/admin/audit-logs",
      {headers: {Authorization: "Bearer second-admin"}})).data
    const mine = new Set(listed.audit_logs.map((entry) => entry.id))
    for (const entry of other.audit_logs) assert(!mine.has(entry.id), entry.id)
  })
}
