import {before, describe} from "node:test"
import {cases} from "./cases.mts"
import {jwt, seedAdmin, unavailable} from "../../auth/admin-fixtures.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// p02_auth admin · auth.spec.ts, 26 declarations pinned byte-for-byte in cases.mts.
//
// 13 of them cannot run in this harness and are listed with their reason in blocked.mjs: they
// mint a reset token through generateResetPasswordTokenWorkflow(container), read a row through
// dbConnection, resolve a module service, or attach a jest.fn to the event bus. The paired
// harness talks to both servers over HTTP only, so there is no container to hand them.
//
// The other 13 are plain /auth/* and /admin/invites HTTP. adminHeaders is filled in before the
// first case runs, because upstream's helper hands back a bearer for a seeded user row and the
// harness fixture only carries a secret API key; the object identity is what the bodies close
// over, so it is mutated rather than replaced.
const noContainer = () => ({
  container: unavailable("Medusa container"),
  getContainer: unavailable("Medusa container"),
  dbConnection: unavailable("test database handle"),
  jest: unavailable("jest mock registry"),
  Modules: unavailable("Medusa module registry"),
  AuthWorkflowEvents: unavailable("Medusa workflow events"),
  generateResetPasswordTokenWorkflow: unavailable("reset-token workflow"),
  generateStoreHeaders: unavailable("store header builder"),
  generatePublishableKey: unavailable("publishable-key seeder"),
})

for (const store of directories()) {
  describe(store.name + " Admin authentication lifecycle", () => {
    const adminHeaders = {}
    before(async () => Object.assign(adminHeaders, await seedAdmin(store)))
    cases({api: store.api, adminHeaders, jwt, ...noContainer()})
  })
}
