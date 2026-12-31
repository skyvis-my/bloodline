// Native RBAC Admin contracts. Each import replays the pinned upstream bodies against the
// native server: ../../parity/rbac-admin-writes covers
// integration-tests/http/__tests__/price-list/admin/rbac.spec.ts and
// fulfillment/admin/fulfillment-sets-rbac.spec.ts, and
// ../../parity/rbac-admin-workflow-engine covers
// integration-tests/http/__tests__/workflow-engine/admin/rbac.spec.ts.
//
// Enforcement lives in ../../../native/admin/lane-rbac-admin: the route map in
// 00_policy_map.sql and the gate wrapped around `shop.admin_request` in
// 10_authorization_gate.sql, which is where every Admin operation reaches PostgreSQL.
import "../../parity/rbac-admin-writes/run.test.mjs"
import "../../parity/rbac-admin-workflow-engine/run.test.mjs"
