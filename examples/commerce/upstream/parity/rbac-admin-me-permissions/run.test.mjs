import {describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// Subject is the native lane; under COMMERCE_SUBJECT=native directories() yields this server
// alone, so the suite is runnable without a reference Medusa boot.
// BLOCKED, NOT RED-YET-GREEN. The native example registers no rbac module: GET /rbac/policies and
// GET /rbac/me/permissions both answer 404 on the running server, and GET /admin/modules lists 20
// keys with no "rbac" entry. No body below can produce a live allow/deny pair today. check.mjs
// prints these as "candidate bodies verified" and they add nothing to the lane parity table;
// registering them in confirmed.txt would claim behavioral parity the app cannot demonstrate.
//
// Kept out of confirmed.txt for that reason. Running it today fails on 404s from every body,
// which is the measurement this suite records, not a flake to retry.
for (const store of directories()) {
  if (store.name !== "market") continue
  const seat = (subject) =>
    ({ headers: { ...store.adminHeaders.headers, Authorization: "Bearer " + subject } })
  describe(store.name + " Admin actor permission expansion RBAC", () => cases({
    api: store.api,
    adminHeaders: store.adminHeaders,
    unscopedReaderHeaders: seat("colleague"),
    scopedReaderHeaders: seat("wide"),
    noRolesHeaders: seat("unseated"),
  }))
}
