import {describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The native lane is the subject here: it is the server that has to answer these denials. The
// reference lane needs a createAdminUser JWT helper for role-carrying actors, which this repo does
// not have yet, so a paired run is handed off rather than approximated here. Under
// COMMERCE_SUBJECT=native, directories() yields this server alone.
//
// These four cases need no seeded document: upstream posts to an execution id that exists on neither
// server, which is exactly why the refusal has to land on the policy check and not on a lookup.
// Nothing is created, so nothing can persist, and the tenant is not part of the decision.
//
// `colleague` is seated with `workflow_execution:read` alone, so a refusal on the run route cannot be
// read as a missing read grant on the others. `wide` is seated with every operation on every
// governed resource and never `*:*`, which is the distinction the run route exists to enforce. It is
// a demo-tenant subject so a refusal here cannot also be a tenant miss; the foreign tenant's admin is
// seated Super Admin, which is the actor the workflow studies use for the tenant-miss 404.
for (const store of directories()) {
  if (store.name !== "market") continue
  const seat = (subject) =>
    ({ headers: { ...store.adminHeaders.headers, Authorization: "Bearer " + subject } })
  describe(store.name + " Admin workflow execution RBAC", () => cases({
    api: store.api,
    adminHeaders: store.adminHeaders,
    readerHeaders: seat("colleague"),
    allOperationsHeaders: seat("wide"),
  }))
}
