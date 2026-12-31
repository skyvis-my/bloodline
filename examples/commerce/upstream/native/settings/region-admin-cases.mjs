import {it} from "node:test"
import {expect} from "expect"

// Slice region-admin: Admin region create validation, pinned verbatim from upstream Medusa
// v2.25.6 integration-tests/modules/__tests__/regions/admin/regions.spec.ts lines 311-320 and
// 322-339 (verified by ./source-check.mjs against the commit in ../../sources.json). Both bodies
// hold as written: the native create route reads only its own members, so an empty payload fails
// the required-name/currency check and a payload carrying "foo" is refused outright
// (examples/commerce/admin/regions/regionsadmin.blood:167,176 -> admin/server.blood:136 ->
// refusal(.Invalid) -> 400 {"error":"invalid","message":"Invalid request"}). Upstream's
// commented-out message assertions are kept as they are in the source; the native messages differ
// and are pinned in region-admin.test.mjs.
//
// Skipped from the same spec, with the blocker for each:
//   31-101   create/update/delete round trip: asserts a metadata member and a flat
//            {id, object, deleted} delete body. The native view has no metadata column
//            (admin/migrations/99/99_country_catalog.sql:266-281) and metadata is a refused member
//            (regionsadmin.blood:167); delete wraps a region member instead
//            (regionsadmin.blood:284-290). Replayed natively in region-admin.test.mjs.
//   103-132  create with ?fields=*payment_providers: POST /admin/regions carries no query policy
//            (admin/operations.blood:689-690), so admission turns any query string into a 404
//            (admin/admission.blood:50). Field selection is asserted as a native gap instead.
//   134-281  provider replace / omit / clear: reachable natively but they assert
//            pp_system_default_2, which the native provider allowlist refuses
//            (regionsadmin.blood:245). Rewritten natively with the allowed ids.
//   283-309  unknown provider answers 404: the native allowlist answers 400 before any lookup.
//   341-443  q search and listing bodies: seed through container.regional, which an HTTP suite
//            has no access to, and compare whole lists with toEqual against two fixture regions.
export function cases({api,adminHeaders}) {
      it("should throw on missing required properties in create", async () => {
        const err = await api
          .post(`/admin/regions`, {}, adminHeaders)
          .catch((e) => e)

        expect(err.response.status).toEqual(400)
        // expect(err.response.data.message).toEqual(
        //   "name must be a string, currency_code must be a string"
        // )
      })
      it("should throw on unknown properties in create", async () => {
        const error = await api
          .post(
            `/admin/regions`,
            {
              foo: "bar",
              currency_code: "usd",
              name: "Test Region",
            },
            adminHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
        // expect(error.response.data.message).toEqual(
        //   "property foo should not exist"
        // )
      })
}
