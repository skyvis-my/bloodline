import {before, describe} from "node:test"
import {cases} from "./cases.mts"
import {generateTotpCode, jwt, makeEnrollTotpFactor, seedAdmin} from "../../auth/admin-fixtures.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// p02_auth admin · mfa.spec.ts, 6 declarations pinned byte-for-byte in cases.mts.
//
// All six are HTTP: enroll a TOTP factor, verify it with a code, then read what the credential,
// the session and the challenge endpoints do with the resulting mfa_required state. Nothing in
// this file needs a container, so blocked.mjs is empty and every declaration is expected to run.
//
// The two helpers upstream kept beside the spec - enrollTotpFactor and the RFC 6238 code
// generator - are ported in auth/admin-fixtures.mjs, outside the pinned region. The reference
// boot (extensions/borm/commerce/medusa/medusa-config.js) sets no auth.options.mfa.encryption_key;
// if that route or the enrollment it returns is refused, that is the finding, and the status comes
// from the server rather than from this runner.
for (const store of directories()) {
  describe(store.name + " Admin MFA HTTP routes", () => {
    const adminHeaders = {}
    before(async () => Object.assign(adminHeaders, await seedAdmin(store)))
    cases({
      api: store.api,
      adminHeaders,
      jwt,
      generateTotpCode,
      enrollTotpFactor: makeEnrollTotpFactor(adminHeaders),
    })
  })
}
