import {describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The native lane is the subject: it is the server that has to answer these denials. The reference
// lane mints its role JWTs with createAdminUser, which this repo does not have, so a paired run is
// handed off instead of approximated here. Under COMMERCE_SUBJECT=native, directories() yields this
// server alone.
//
// Seats are chosen so each assertion stays attributable to policies. `second-admin` is the tenant
// that seeds the graph, reads it back and plays both allowed roles. It holds `*:*`, so the allowed
// cases here prove the gate lets a named-policy write through; that they need the named policies
// rather than the wildcard is proven by `wide` in ../rbac-admin-workflow-engine/run.test.mjs, which
// holds every operation on the governed resources and never `*:*`, and by the deny cases below.
// `colleague` is the denied role, seated with the price_list policies
// and `fulfillment_set:read` but no price write grant and no `fulfillment_set:update`; the guard
// consults only the route map and that seat's grants, so its 403 cannot come from a row lookup.
// Upstream's `adminHeaders` is the instance Super Admin, which the native Super Admin seat mirrors.
for (const store of directories()) {
  if (store.name !== "market") continue
  const seat = (subject) =>
    ({ headers: { ...store.adminHeaders.headers, Authorization: "Bearer " + subject } })
  describe(store.name + " Admin price and fulfillment writes with RBAC", () => cases({
    api: store.api,
    adminHeaders: seat("second-admin"),
    priceListEditorHeaders: seat("colleague"),
    priceEditorHeaders: seat("second-admin"),
    creatorHeaders: seat("colleague"),
    editorHeaders: seat("second-admin"),
  }))
}
