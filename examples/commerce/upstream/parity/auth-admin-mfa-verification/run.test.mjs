import {describe} from "node:test"
import {cases} from "./cases.mts"
import {enrollmentCode, generateTotpCode, jwt, unavailable} from "../../auth/admin-fixtures.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// p02_auth admin · mfa-verification.spec.ts, 4 declarations pinned byte-for-byte in cases.mts.
//
// Pinned, and none of them can be confirmed in this harness. Two independent reasons, both recorded
// per declaration in blocked.mjs:
//
//   1. Every body seeds its identity through getContainer() - userModule.createUsers and
//      authModule.updateAuthIdentities - and reads the resulting claims back with jwt.decode.
//      There is no container on either side of a paired run.
//   2. Even with a seed route, the spec runs against its own Medusa config fixture
//      (integration-tests/http/__fixtures__/auth-mfa-verification/medusa-config.js), which sets
//      projectConfig.http.authVerificationsPerActor.user to an email/emailpass rule and an
//      auth.options.mfa.encryption_key. The reference boot for this harness
//      (extensions/borm/commerce/medusa/medusa-config.js) has neither, so the verification gate
//      these declarations assert against does not exist on the reference server. Changing that
//      config is a shared-boot decision, not something a candidate suite should do on its own.
//
// The source inventory is still real: 4 of the 66 p02_auth declarations, with their exact
// assertions, readable and diffable here.
for (const store of directories()) {
  describe(store.name + " Admin MFA with email verification", () => {
    cases({
      api: store.api,
      adminHeaders: store.adminHeaders,
      jwt,
      enrollmentCode,
      generateTotpCode,
      getContainer: unavailable("Medusa container"),
      Modules: unavailable("Medusa module registry"),
      createUserWithMfa: unavailable("MFA identity seeder"),
      createAuthMfaChallenge: unavailable("MFA challenge seeder"),
    })
  })
}
