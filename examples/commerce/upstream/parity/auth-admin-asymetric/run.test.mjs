import {before, describe} from "node:test"
import {cases} from "./cases.mts"
import {jwt, seedAdmin, unavailable} from "../../auth/admin-fixtures.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// p02_auth admin · auth-asymetric.spec.ts, 14 declarations pinned byte-for-byte in cases.mts.
//
// Same shape as auth-admin-session: 5 declarations are not executable over HTTP and are listed
// with their reason in blocked.mjs. This spec is the asymmetric-key variant of the same
// lifecycle - it reads projectConfig.http.jwtSecret out of the container to sign a token by hand,
// which is precisely the value the paired harness cannot reach from outside the process. The
// other 9 exercise the same routes as the session suite, so their pins are a second witness of
// the lifecycle under a different key configuration, not a wider behaviour surface.
const noProcess = () => ({
  container: unavailable("Medusa container"),
  dbConnection: unavailable("test database handle"),
  generateResetPasswordTokenWorkflow: unavailable("reset-token workflow"),
  ContainerRegistrationKeys: unavailable("container registration keys"),
})

for (const store of directories()) {
  describe(store.name + " Admin asymmetric authentication", () => {
    const adminHeaders = {}
    before(async () => Object.assign(adminHeaders, await seedAdmin(store)))
    cases({api: store.api, adminHeaders, jwt, ...noProcess()})
  })
}
