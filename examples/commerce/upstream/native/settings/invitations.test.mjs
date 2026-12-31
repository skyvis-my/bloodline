// Native invitation settings, exercised against the native market server only (fixture index 0).
//
// Pinned source of truth: Medusa v2.25.6, commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9,
// integration-tests/http/__tests__/invite/admin/invite.spec.ts rows 38-101, 103-122, 219-227,
// 228-238 and 538-553, already held verbatim by ../../parity/invite/cases.mjs and verified by
// ../check.mjs. This slice pins no new upstream text: it runs that module and adds native-first
// checks, so it needs no invitations-cases.mjs or invitations.ranges.json.
//
// The invite table is shared with every other suite in one native run. Setup and cleanup here
// touch only the invitation ids and staff rows this file created (issued, staffed); the upstream
// beforeEach that clears every invitation is safe only in a paired one-suite run.

import {describe, it, before, after} from "node:test"
import {expect} from "expect"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases as pinnedInvites} from "../../parity/invite/cases.mjs"

const [{api, adminHeaders}] = directories()

const TOKEN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const bearer = (subject) => ({headers: {Authorization: `Bearer ${subject}`}})
// An axios rejection carries the refusal in e.response and a resolved call is returned unchanged,
// so each assertion below reads the status either way and flags the case that answered 2xx.
const settled = (promise) => promise.then((response) => response, (fault) => fault?.response)

const issued = []
const staffed = []
async function issue(body) {
  const {data} = await api.post("/admin/invites", body, adminHeaders)
  if (data.invite?.id) issued.push(data.invite.id)
  return data.invite
}
async function release() {
  for (const id of issued.splice(0)) {
    await api.delete("/admin/invites/" + id, adminHeaders).catch(() => {})
  }
  for (const id of staffed.splice(0)) {
    await api.delete("/admin/users/" + id, adminHeaders).catch(() => {})
  }
}

// Blocked by capabilities the native server does not mount, read off admin/operations.blood (it
// registers /admin, /store and /file-upload only), admin/access/invites.blood and
// admin/admission.blood:
//   38-101   needs POST /auth/user/emailpass/register, and its list body asserts an empty table
//   103-122  needs POST /auth/session, which mints the session cookie the body presents
//   219-227  posts a {} body, and POST /admin/invites/{id}/resend declares no body at all
//   538-553  expects a refusal naming the role handles, where the native 400 detail is plain
// The RBAC warm-up in parity/invite/run.test.mjs is not reproduced: there is no GET /rbac/roles,
// and the native seat validator is a closed set, so an unknown handle never reaches a module.
const PINNED_SKIP =
  "no /auth/user/emailpass/register, /auth/session or /rbac/roles route, and " +
  "POST /admin/invites/{id}/resend and GET /admin/invites take no body or selectors on a shared table"

describe("native invitations", () => {
  let storeId

  before(async () => {
    const {data} = await api.get("/admin/stores", adminHeaders)
    expect(Array.isArray(data.stores)).toBe(true)
    expect(data.stores.length).toBeGreaterThan(0)
    storeId = data.stores[0].id
  })
  after(release)

  describe("pinned upstream bodies", {skip: PINNED_SKIP}, () => {
    const seed = {}
    before(async () => {
      Object.assign(seed, await issue({email: "invite@medusa-commerce.com"}))
    })
    pinnedInvites({api, adminHeaders, invite: seed})
  })

  describe("issued invitations", () => {
    it("keeps the one-time token on the granting write only", async () => {
      const created = await issue({email: "native-invitations-basic@medusa.test"})
      expect(created).toEqual(expect.objectContaining({
        id: expect.stringMatching(/^invite_/),
        object: "invite",
        email: "native-invitations-basic@medusa.test",
        role: null,
        roles: [],
      }))
      expect(created.token).toEqual(expect.stringMatching(TOKEN))
      for (const field of ["created_at", "sent_at", "expires_at"]) {
        expect(typeof created[field]).toEqual("string")
      }

      const read = (await api.get("/admin/invites/" + created.id, adminHeaders)).data.invite
      expect(read.token).toBeUndefined()
      const listed = (await api.get("/admin/invites", adminHeaders)).data.invites
        .find((row) => row.id === created.id)
      expect(listed).toEqual(read)
      expect(listed.token).toBeUndefined()
    })

    it("carries the optional role, the offered seats and the metadata", async () => {
      const single = await issue({email: "native-invitations-role@medusa.test", role: "staff"})
      expect(single.role).toEqual("staff")
      expect(single.roles).toEqual([])

      const seated = await issue({
        email: "native-invitations-seats@medusa.test",
        metadata: {note: "welcome"},
        roles: [{role_id: "viewer"}, {role_id: "staff", scopes: [{type: "store", id: storeId}]}],
      })
      expect(seated.metadata).toEqual({note: "welcome"})
      expect(seated.roles).toEqual([
        expect.objectContaining({role: "staff", scope: "store", scope_id: storeId}),
        expect.objectContaining({role: "viewer", scope: null, scope_id: null}),
      ])
      expect(seated.id).not.toEqual(single.id)
    })

    it("refuses seats, roles and places the directory cannot hold", async () => {
      const address = "native-invitations-bogus@medusa.test"
      const unknown = await settled(api.post("/admin/invites",
        {email: address, roles: [{role_id: "non_existent_role_id"}]}, adminHeaders))
      expect(unknown?.status).toEqual(400)
      // Upstream answers with the handles it rejected. The native detail is the plain 400 text,
      // because admin.invites.rejection is wired for POST /admin/stores only (admin/server.blood:442).
      expect(unknown.data.message).toEqual("Invalid request")
      // The refusal was about the seat: the address is still free to invite.
      expect((await issue({email: address})).email).toEqual(address)

      const renamed = await settled(api.post("/admin/invites",
        {email: "native-invitations-manager@medusa.test", role: "manager"}, adminHeaders))
      expect(renamed?.status).toEqual(400)

      const doubled = await settled(api.post("/admin/invites", {
        email: "native-invitations-both@medusa.test", role: "admin",
        roles: [{role_id: "viewer"}],
      }, adminHeaders))
      expect(doubled?.status).toEqual(400)

      const elsewhere = await settled(api.post("/admin/invites", {
        email: "native-invitations-elsewhere@medusa.test",
        roles: [{role_id: "viewer", scopes: [{type: "store", id: "store_second"}]}],
      }, adminHeaders))
      expect(elsewhere?.status).toEqual(404)
    })

    it("keeps one pending invitation per address", async () => {
      const address = "native-invitations-dup@medusa.test"
      const pending = await issue({email: address})
      expect((await settled(api.post("/admin/invites", {email: address}, adminHeaders)))?.status)
        .toEqual(400)
      expect((await settled(api.post("/admin/invites", {email: address.toUpperCase()},
        adminHeaders)))?.status).toEqual(400)

      const reused = await settled(api.post("/admin/invites",
        {id: pending.id, email: "native-invitations-other@medusa.test"}, adminHeaders))
      expect(reused?.status).toBeGreaterThanOrEqual(400)
      expect((await api.get("/admin/invites/" + pending.id, adminHeaders)).data.invite.email)
        .toEqual(address)

      // A replaced invitation may name the same person, so the address frees with the row.
      expect((await api.delete("/admin/invites/" + pending.id, adminHeaders)).data)
        .toEqual({id: pending.id, object: "invite", deleted: true})
      expect(await issue({id: pending.id, email: address}))
        .toEqual(expect.objectContaining({id: pending.id, email: address}))
    })

    it("lists one fixed page that answers no selector", async () => {
      const mine = await issue({email: "native-invitations-page@medusa.test"})
      const {data} = await api.get("/admin/invites", adminHeaders)
      expect(Object.keys(data).sort()).toEqual(["count", "invites", "limit", "offset"])
      expect(data.offset).toEqual(0)
      expect(data.limit).toEqual(50)
      expect(data.invites.length).toBeLessThanOrEqual(50)
      expect(data.count).toBeGreaterThanOrEqual(data.invites.length)
      expect(data.invites.every((row) => row.token === undefined)).toBe(true)
      expect(data.invites.some((row) => row.id === mine.id)).toBe(true)
      // Ordered by the send time, then the handle, the keys invites_order_idx walks.
      expect(data.invites.every((row, at) => {
        if (at === 0) return true
        const made = Date.parse(data.invites[at - 1].created_at)
        const here = Date.parse(row.created_at)
        return made < here || (made === here && data.invites[at - 1].id <= row.id)
      })).toBe(true)

      const page = await settled(api.get("/admin/invites?limit=1&offset=1", adminHeaders))
      expect(page?.status).toEqual(404)
      expect(page.data.message).toEqual("Resource not found")

      const shopper = await settled(api.get("/admin/invites", bearer("alice")))
      expect(shopper?.status).toEqual(403)

      const neighbour = (await api.get("/admin/invites", bearer("second-admin"))).data
      expect(neighbour.invites.some((row) => row.id === mine.id)).toBe(false)
    })

    it("addresses one invitation inside the granting shop", async () => {
      const mine = await issue({email: "native-invitations-scope@medusa.test"})
      const absent = await settled(api.get("/admin/invites/invite_absent", adminHeaders))
      expect(absent?.status).toEqual(404)
      expect(absent.data.message).toEqual("Resource not found")
      expect((await settled(api.get("/admin/invites/INVITE_BAD", adminHeaders)))?.status)
        .toEqual(404)

      const foreign = await settled(api.get("/admin/invites/" + mine.id, bearer("second-admin")))
      expect(foreign?.status).toEqual(404)
      const rotated = await settled(api.post("/admin/invites/" + mine.id + "/resend", undefined,
        bearer("second-admin")))
      expect(rotated?.status).toEqual(404)
      expect((await api.get("/admin/invites/" + mine.id, adminHeaders)).data.invite.id)
        .toEqual(mine.id)
    })

    it("rotates the token on a resend and keeps the window", async () => {
      const created = await issue({email: "native-invitations-resend@medusa.test"})
      const resent = (await api.post("/admin/invites/" + created.id + "/resend", undefined,
        adminHeaders)).data.invite
      expect(resent.id).toEqual(created.id)
      expect(resent.email).toEqual(created.email)
      expect(resent.token).toEqual(expect.stringMatching(TOKEN))
      expect(resent.token).not.toEqual(created.token)
      expect(Date.parse(resent.expires_at)).toBeGreaterThanOrEqual(Date.parse(created.expires_at))
      expect((await api.get("/admin/invites/" + created.id, adminHeaders)).data.invite.token)
        .toBeUndefined()

      // The route declares no body, which is why the pinned resend body cannot run unchanged here.
      const talking = await settled(api.post("/admin/invites/" + created.id + "/resend", {},
        adminHeaders))
      expect(talking?.status).toEqual(400)
      expect((await settled(api.post("/admin/invites/invite_absent/resend", undefined,
        adminHeaders)))?.status).toEqual(404)
    })

    it("revokes an invitation by deleting it", async () => {
      const doomed = await issue({email: "native-invitations-revoke@medusa.test"})
      expect((await api.delete("/admin/invites/" + doomed.id, adminHeaders)).data)
        .toEqual({id: doomed.id, object: "invite", deleted: true})
      expect((await settled(api.get("/admin/invites/" + doomed.id, adminHeaders)))?.status)
        .toEqual(404)
      const listed = (await api.get("/admin/invites", adminHeaders)).data.invites
      expect(listed.some((row) => row.id === doomed.id)).toBe(false)
      expect((await settled(api.delete("/admin/invites/" + doomed.id, adminHeaders)))?.status)
        .toEqual(404)
      expect((await settled(api.post("/admin/invites/" + doomed.id + "/resend", undefined,
        adminHeaders)))?.status).toEqual(404)
    })
  })

  describe("redemption", () => {
    const subject = "bob"
    const offer = {}

    before(async () => {
      // The native server has no password provider: the acting subject is the bearer the host
      // names, and an invitation opens for the shopper profile whose address it names.
      const {data} = await api.get("/store/customers/me", bearer(subject))
      offer.email = data.customer.email
      expect(offer.email).toEqual(expect.any(String))
      expect((await settled(api.get("/admin/users/" + subject, adminHeaders)))?.status).toEqual(404)
      Object.assign(offer, await issue({
        email: offer.email,
        roles: [{role_id: "viewer"}, {role_id: "staff", scopes: [{type: "store", id: storeId}]}],
      }))
      expect(offer.token).toEqual(expect.stringMatching(TOKEN))
    })

    it("refuses every actor and body that is not the invited shopper", async () => {
      const accept = "/admin/invites/accept?token=" + offer.token
      // Upstream rejects an already-authenticated admin with 400 text; the native gate is the
      // admin flag itself (admin/admission.blood:34, admin/access/invites.blood:633).
      expect((await settled(api.post(accept, {first_name: "Admin"}, adminHeaders)))?.status)
        .toEqual(403)
      expect((await settled(api.post(accept, {first_name: "Wrong"}, bearer("alice"))))?.status)
        .toEqual(404)

      const replay = await settled(api.post(accept, {first_name: "Bob"}, {
        headers: {...bearer(subject).headers, "Idempotency-Key": "native-invitations-redeem"},
      }))
      expect(replay?.status).toEqual(400)

      // Nothing in the body picks the address, the seat or the handle itself.
      for (const body of [{email: "someone-else@medusa.test"}, {role: "admin"}, {first_name: ""}, []]) {
        expect((await settled(api.post(accept, body, bearer(subject))))?.status).toEqual(400)
      }

      expect((await settled(api.post("/admin/invites/accept?token=not-a-token",
        {first_name: "Bob"}, bearer(subject))))?.status).toEqual(400)
      expect((await settled(api.post(
        "/admin/invites/accept?token=00000000-0000-4000-8000-000000000000",
        {first_name: "Bob"}, bearer(subject))))?.status).toEqual(404)
    })

    it("files the staff record the invitation describes", async () => {
      const {data} = await api.post("/admin/invites/accept?token=" + offer.token,
        {first_name: "Bob", last_name: "Invited"}, bearer(subject))
      expect(data.user).toEqual(expect.objectContaining({
        id: subject,
        email: offer.email,
        first_name: "Bob",
        last_name: "Invited",
      }))
      // The accepted role falls back to the lowest seat the invitation offered, so it is one of
      // the handles the closed set carries rather than a value the redeeming body chose.
      expect(["admin", "staff", "viewer"]).toContain(data.user.role)
      staffed.push(subject)

      const roster = (await api.get("/admin/users/" + subject + "/roles", adminHeaders)).data
      expect(roster.count).toEqual(roster.roles.length)
      expect(roster.roles).toEqual([
        expect.objectContaining({role: "viewer", scope: null, scope_id: null, granted_by: offer.id}),
        expect.objectContaining({role: "staff", scope: "store", scope_id: storeId,
          granted_by: offer.id}),
      ])

      // Burning the token is the single-use gate: the row and its digest leave together.
      expect((await settled(api.get("/admin/invites/" + offer.id, adminHeaders)))?.status)
        .toEqual(404)
      expect((await settled(api.post("/admin/invites/accept?token=" + offer.token,
        {first_name: "Again"}, bearer(subject))))?.status).toEqual(404)

      // The address is staffed now, which speaks for it just as a pending invitation does.
      expect((await settled(api.post("/admin/invites", {email: offer.email}, adminHeaders)))?.status)
        .toEqual(400)
    })
  })
})
