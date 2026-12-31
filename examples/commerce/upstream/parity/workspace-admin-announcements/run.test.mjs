import {describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// Pinned candidate suite, skipped on both servers until the route exists.
//
// Reference Medusa serves /admin/cloud/announcement-preferences from the Medusa Cloud module, which the
// disposable application in ../run.sh does not install, so all five bodies answer 404 there. The native
// server answers 404 too: examples/commerce/upstream/routes.txt lists no /admin/cloud/* path, and no
// handler under examples/commerce/admin dispatches one. Running the bodies unconditionally would report
// a route gap as a behavioral failure, so they stay registered and skipped with this reason.
//
// The persistence half already exists off the request path: native/admin/p19_workflow/p19_sql_writes.sql
// creates public.p19_cloud_preferences (one row per tenant and category, UNIQUE (tenant, category),
// boolean NOT NULL DEFAULT true) and shop.p19_cloud_preferences_get / _update implement the default-true
// read, the partial update that keeps the other categories and the 400 for an unknown category. That is
// tenant-scoped, not actor-scoped, which is what the "should share the preferences between users" body
// requires. Unwiring is the route and its registration, not the data layer.
//
// To promote this suite: register GET and POST /admin/cloud/announcement-preferences in routes.txt and
// the Admin public allowlist, bind them to the p19 functions above through the tenant actor, drop the skip
// option, and re-run `sh examples/commerce/run.sh parity workspace-admin-announcements`. Add the suite to
// confirmed.txt only after both servers pass. See /tmp/commerce-parity2.d0420b/24/handoff.md.
for (const store of directories()) describe(store.name+" admin cloud announcement preferences",{skip:"no /admin/cloud route on either server"},()=>cases(store))
