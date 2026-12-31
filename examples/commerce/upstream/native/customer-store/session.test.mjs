// Lane p15_customer, scope store: the Store customer session surface. Market only, like the rest of
// native/ — directories()[0] is the native server at MARKET_BASE; the reference server is never used.
//
// Locally authored, not pinned. The bodies of customer/store/customer.spec.ts obtain their actor
// from Medusa's own auth module (POST /auth/customer/emailpass/register, then a Bearer signup token),
// and market maps a closed host identity set instead (storefront/auth.blood:3-13) with no customer
// auth provider behind it. So the reference bodies have no market counterpart to reuse, and this
// suite instead pins the boundary market does enforce on the same routes. The reference side of the
// pairing is ../parity/customer-store-signup/run.test.mjs.
//
// Run: sh run.sh native contracts customer-store
import {describe, it} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {refusalMessage} from "../payments/fixture.mjs"

const [{api, adminHeaders}] = directories()
const session = who => ({headers: {Authorization: "Bearer " + who}})
const any = () => true

describe("native Store customer session", () => {
  it("refuses a caller the host identity map does not know", async () => {
    // /store/customers/me is not in the credential-exempt pattern list (admin/server.blood:555),
    // so a missing bearer is denied before the handler and an unmapped bearer never reaches a row.
    for (const headers of [{}, session("carol")]) {
      const refused = await api.get("/store/customers/me", {...headers, validateStatus: any})
      assert.equal(refused.status, 403)
      assert.equal(refused.data.message, refusalMessage(403))
      assert.equal(refused.data.customer, undefined)
    }
  })

  it("refuses a registration with no actor, in the unauthorized projection", async () => {
    // customer/store/customer.spec.ts:62 expects 401 here too, but for Medusa's own reason.
    // market answers at the credential gate (admin/server.blood:50-52), before any customer read.
    const anonymous = await api.post("/store/customers",
      {email: "guest@native.test", first_name: "Guest", last_name: "Shopper"},
      {headers: {}, validateStatus: any})
    assert.equal(anonymous.status, 401)
    assert.deepEqual(anonymous.data, {type: "unauthorized", message: "Unauthorized"})
    const listed = (await api.get("/admin/customers?email=guest@native.test",
      adminHeaders)).data.customers
    assert.deepEqual(listed, [])
  })

  it("keeps the customer off the cookie channel", async () => {
    // A store subject is a bearer only; bearer_only (admin/server.blood:563-568) denies any request
    // that also carries a Cookie, so a session cookie can never name a customer.
    const mixed = await api.get("/store/customers/me",
      {headers: {...session("alice").headers, Cookie: "bob=alice"}, validateStatus: any})
    assert.equal(mixed.status, 403)
  })

  it("binds exactly one customer to a session subject", async () => {
    const body = {email: "session@native.test", first_name: "Session", last_name: "Shopper"}
    // Suites share one database, so the first call opens the subject or finds it already opened.
    const opened = await api.post("/store/customers", body,
      {...session("newbie"), validateStatus: status => status === 200 || status === 409})
    assert.ok([200, 409].includes(opened.status), "market refused to open the newbie subject")
    const again = await api.post("/store/customers", body, {...session("newbie"), validateStatus: any})
    assert.equal(again.status, 409)
    const mine = (await api.get("/store/customers/me", session("newbie"))).data.customer
    assert.equal(mine.has_account, true)
    assert.ok(mine.id, "the session read projected no customer id")
    if (opened.status === 200) assert.equal(mine.id, opened.data.customer.id)
  })

  it("projects only the presenting subject's own customer", async () => {
    // The seed opens demo/alice, demo/bob and second/other; the body above opened demo/newbie.
    // Nothing here keys on email, so a leaked row from another tenant or subject would collide.
    const ids = {}
    for (const who of ["alice", "bob", "newbie", "other"]) {
      const found = await api.get("/store/customers/me", {...session(who), validateStatus: any})
      assert.equal(found.status, 200, who + " lost its own customer")
      assert.equal(found.data.customer.has_account, true)
      ids[who] = found.data.customer.id
    }
    assert.equal(new Set(Object.values(ids)).size, 4,
      "two subjects or tenants resolved to one customer row")
  })
})
