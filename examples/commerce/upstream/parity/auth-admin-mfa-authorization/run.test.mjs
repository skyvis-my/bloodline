import {before, describe} from "node:test"
import {cases} from "./cases.mts"
import {
  ADMIN, enrollmentCode, generateTotpCode, jwt, makeCompleteMfa, makeEnrollAdminFactor,
  makeLoginBeforeMfa, makeLoginWithoutCompletingMfa, seedAdmin, unavailable,
} from "../../auth/admin-fixtures.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// p02_auth admin · mfa-authorization.spec.ts, 16 declarations pinned byte-for-byte in cases.mts.
//
// 15 are HTTP and are expected to run. The one exception, named in blocked.mjs, completes a
// password reset through generateResetPasswordTokenWorkflow(getContainer()), which the paired
// harness has no way to reach.
//
// Upstream seeds two identities with createAdminUser through the container: admin@medusa.js, which
// is what every body here signs in as, and other-admin@medusa.js, which the cross-identity
// declaration addresses with otherAdminHeaders. Both are rebuilt over the routes that first
// pinned declaration tests. The object identities are what the bodies close over, so the bearer is
// written into them at run time instead of being replaced.
//
// One hazard worth stating rather than hiding: upstream got a fresh database per spec file, and
// enabling a factor here is not undone between cases. The suite therefore reads in file order -
// the "before MFA was enabled" group first - and a later login can legitimately see mfa_required
// where the original saw it absent. That shows up as a failure on the affected declaration, not as
// a passing pin.
const OTHER_EMAIL = "other-admin@medusa.js"

for (const store of directories()) {
  describe(store.name + " Admin MFA authorization", () => {
    const adminHeaders = {}
    const otherAdminHeaders = {headers: {}}
    before(async () => {
      Object.assign(adminHeaders, await seedAdmin(store))
      Object.assign(otherAdminHeaders.headers,
        (await seedAdmin(store, OTHER_EMAIL)).headers ?? {})
    })
    const loginWithoutCompletingMfa = makeLoginWithoutCompletingMfa(ADMIN)
    cases({
      api: store.api,
      adminHeaders,
      otherAdminHeaders,
      EMAIL: ADMIN.email,
      PASSWORD: ADMIN.password,
      jwt,
      enrollmentCode,
      generateTotpCode,
      enrollTotpFactor: makeEnrollAdminFactor(adminHeaders),
      loginWithoutCompletingMfa,
      loginBeforeMfa: makeLoginBeforeMfa(ADMIN),
      completeMfa: makeCompleteMfa(loginWithoutCompletingMfa),
      getContainer: unavailable("Medusa container"),
      generateResetPasswordTokenWorkflow: unavailable("reset-token workflow"),
    })
  })
}
