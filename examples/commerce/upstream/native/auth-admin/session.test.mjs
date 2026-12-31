// p02_auth admin · native session ledger
//
// Upstream anchor: integration-tests/http/__tests__/auth/admin/auth.spec.ts at
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9. session-cases.mjs names the exact declaration each
// case below reproduces: session exchange, single-use replay, actor-type isolation, refresh
// rotation and preservation, credential/session kind separation, sign-out, and tenant scope.
//
// These are the acceptance criteria for native/admin/lane-auth-admin/00_session_registry.sql
// and the mount in /tmp/commerce-parity2.d0420b/3/handoff.md. Until /auth/* is declared in
// admin/operations.blood every request answers 404 and this group fails; it is written first on
// purpose, so the patch lands against a check instead of a claim.
//
// Adaptation, and it is the only one: Medusa carries the session in a `connect.sid` cookie and
// the credential in an Authorization header, and the native adapter has no cookie jar. The
// exchange therefore returns the same secret in `data.token` as well as in `data.cookie`, and
// the caller sends it back in the body. The state machine under test is unchanged: one live
// grant per secret, a single-use exchange, rotation that retires the presented secret, and a
// credential that never outlives the identity change made after it.
import {describe, before, it} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {emailpass} from "./session-cases.mjs"

const [{api}] = directories()
const GRANT = /^sess_[0-9a-f]{32}$/

// Upstream reads the status off the settled response rather than letting axios throw, because
// the refusal cases are entirely about the code a rejected promise would hide.
const settled = (request) => request
  .then((response) => ({status: response.status, data: response.data ?? {}}))
  .catch((error) => error.response
    ? {status: error.response.status, data: error.response.data ?? {}}
    : {status: 0, data: {}})

const register = (identifier, actor = "user") => settled(
  api.post(emailpass(actor, "register"), {identifier, password: "parity-secret"}))
const exchange = (token, actor) => settled(api.post("/auth/session",
  actor === undefined ? {token} : {token, actor_type: actor}))
const refresh = (token) => settled(api.post("/auth/token/refresh", {token}))
const signout = (token) => settled(api.delete("/auth/session", {data: {token}}))

// Each case mints its own identity, so the group replays in any order. Upstream cannot say the
// same: its lifecycle block threads one account through seven declarations.
let seeded
describe("native Admin auth · session ledger", () => {
  before(async () => {
    const created = await register("ledger@auth-admin.native")
    assert.equal(created.status, 201, "registration must hand back a credential before the ledger can be read")
    seeded = created.data
  })

  it("exchanges a credential token for a session grant", async () => {
    const token = (await register("exchange@auth-admin.native")).data.token
    assert.match(token, GRANT, "the credential has to be a ledger grant, not an undurable random string")
    const granted = await exchange(token)
    assert.equal(granted.status, 200)
    assert.equal(granted.data.authenticated, true)
    assert.match(granted.data.token, GRANT)
    assert.equal(granted.data.cookie, `connect.sid=${granted.data.token}`)
    assert.equal(granted.data.actor_type, "user")
    assert.ok(granted.data.expires_at, "a grant with no lifetime can never be shown to expire")
  })

  it("refuses to exchange the same credential twice", async () => {
    const token = (await register("single@auth-admin.native")).data.token
    assert.equal((await exchange(token)).status, 200)
    assert.equal((await exchange(token)).status, 401,
      "the exchange is single-use, so the same secret cannot buy a second session")
  })

  it("answers an unknown credential and a malformed one alike", async () => {
    const absent = await exchange(`sess_${"0".repeat(32)}`)
    const malformed = await exchange("not-a-grant")
    assert.equal(absent.status, 401)
    assert.equal(malformed.status, 401)
    // The grammar is public knowledge, so separating the two would map which credentials exist.
    assert.deepEqual(malformed.data, absent.data)
  })

  it("rejects an exchange body that is not exactly one credential", async () => {
    assert.equal((await settled(api.post("/auth/session", {}))).status, 400)
    assert.equal((await settled(api.post("/auth/session",
      {token: seeded.token, unexpected: true}))).status, 400)
    assert.equal((await settled(api.post("/auth/session", {token: 7}))).status, 400)
    assert.equal((await settled(api.post("/auth/session",
      {token: seeded.token, actor_type: "robot"}))).status, 400)
  })

  it("keeps a customer credential out of a staff session", async () => {
    const shopper = await register("isolated@auth-admin.native", "customer")
    assert.equal(shopper.status, 201)
    const crossed = await exchange(shopper.data.token, "user")
    assert.equal(crossed.status, 401,
      "a customer credential never becomes a staff session, and the refusal is the one a bad secret gets")
    // The refusal happens before consumption, so the credential is still live for its own actor.
    assert.equal((await exchange(shopper.data.token, "customer")).status, 200)
  })

  it("rotates the credential on refresh and retires the presented secret", async () => {
    const token = (await register("rotate@auth-admin.native")).data.token
    const turned = await refresh(token)
    assert.equal(turned.status, 200)
    assert.match(turned.data.token, GRANT)
    assert.notEqual(turned.data.token, token)
    assert.equal((await refresh(token)).status, 401,
      "the presented secret is dead from the moment a refresh succeeds")
    assert.equal((await refresh(turned.data.token)).status, 200)
  })

  it("carries the identity and the provider across a refresh", async () => {
    const turned = await refresh(seeded.token)
    assert.equal(turned.status, 200)
    assert.equal(turned.data.actor_type, "user")
    assert.equal(turned.data.auth_provider, "emailpass",
      "the provider travels with the grant, which is what pins a token to one auth type")
  })

  it("refuses a session grant on the credential-only routes", async () => {
    const token = (await register("kinds@auth-admin.native")).data.token
    const granted = (await exchange(token)).data
    assert.equal((await refresh(granted.token)).status, 401,
      "a session secret is not a credential: the two kinds never substitute for each other")
    assert.equal((await exchange(granted.token)).status, 401)
  })

  it("clears the session and refuses it afterwards", async () => {
    const token = (await register("signout@auth-admin.native")).data.token
    const granted = (await exchange(token)).data
    assert.equal((await signout(granted.token)).status, 200)
    assert.equal((await signout(granted.token)).status, 401,
      "a cleared session is gone rather than paused, so the second call has nothing left to revoke")
    assert.equal((await exchange(granted.token)).status, 401,
      "a revoked grant never exchanges back into a credential")
  })

  it("holds one tenant's grants out of another tenant's reach", async () => {
    const token = (await register("tenant@auth-admin.native")).data.token
    // Bearer other resolves to the second tenant in the fixture identity map, so the same
    // secret has to find no live grant there and still work in its own tenant.
    const foreign = await settled(api.post("/auth/session", {token},
      {headers: {Authorization: "Bearer other"}}))
    assert.ok([401, 403].includes(foreign.status), `expected a refusal, got ${foreign.status}`)
    assert.equal((await exchange(token)).status, 200)
  })
})
