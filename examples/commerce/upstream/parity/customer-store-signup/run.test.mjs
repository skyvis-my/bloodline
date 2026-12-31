// Lane p15_customer, scope store: Store signup identity plus the ensurePublishableApiKey
// middleware group of customer/store/customer.spec.ts.
//
// The bodies in ./cases.mjs are pinned upstream text (./ranges.json, commit in
// ../../sources.json). This runner only supplies the setup those bodies assume: one publishable
// key of this lane's own, bound to a sales channel of this lane's own, so a re-run never widens
// another suite's publishable scope, and a teardown that removes the customer the signup body
// registers.
//
// Reference-only, like the market-only lanes that use the mirror idiom. market cannot pair here
// for two independent reasons, both of which are the server's design rather than a defect:
//   - there is no customer auth provider to register against. storefront/auth.blood maps a
//     closed set of fixture bearers, so POST /auth/customer/emailpass/register, which the
//     identity body uses to obtain its actor, does not exist on market.
//   - a missing publishable key is a valid scope. admin/access/scope.blood:4 returns the empty
//     selector when the header is absent, and admin/server.blood:207 only answers with Medusa's
//     "A valid publishable key is required to proceed with the request" on the product routes,
//     not on /store/customers.
// What market does enforce for the same surface is pinned by ../native/customer-store/session.test.mjs.
//
// The remaining declarations of this spec are deliberately absent. Bodies 125-200 and 202-255
// register the same fixed address, and 125-200 asserts the whole customer table holds exactly two
// rows, so both need the per-test database reset upstream gets from medusaIntegrationTestRunner;
// run.sh already special-cases one such suite for the same reason (run.sh:47-51, shipping-profile).
// Bodies 257-299 and 330-543 drive the auth module directly (setAuthAppMetadataStep,
// getAuthUserProviderFromRawHeader) and have no HTTP equivalent. See the lane handoff.
import {after, before, describe} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const signupEmail = "newcustomer@medusa.js"

for (const {name, api, adminHeaders} of directories()) {
  if (name === "market") continue
  const label = "Store signup " + randomUUID().slice(0, 8)
  const storeHeaders = {headers: {}}
  const created = []

  async function create(resource, key, body) {
    const record = (await api.post("/admin/" + resource, body, adminHeaders)).data[key]
    assert.ok(record?.id, "reference server created no " + resource)
    created.push([resource, record.id])
    return record
  }

  describe(name + " Store customer signup", () => {
    before(async () => {
      const channel = await create("sales-channels", "sales_channel", {name: label})
      const key = await create("api-keys", "api_key", {title: label, type: "publishable"})
      await api.post("/admin/api-keys/" + key.id + "/sales-channels", {add: [channel.id]}, adminHeaders)
      storeHeaders.headers["x-publishable-api-key"] = key.token
      assert.ok(storeHeaders.headers["x-publishable-api-key"], "publishable key carried no token")
    })

    after(async () => {
      // The identity body registers one customer and the middleware bodies persist nothing, but the
      // customer table is shared with every other lane in this disposable database.
      const listed = (await api.get("/admin/customers?limit=100", adminHeaders)).data.customers ?? []
      for (const row of listed.filter(row => row.email === signupEmail)) {
        await api.delete("/admin/customers/" + row.id, adminHeaders).catch(() => {})
      }
      for (const [resource, id] of created.reverse()) {
        await api.delete("/admin/" + resource + "/" + id, adminHeaders).catch(error => {
          if (![404, 409].includes(error.response?.status)) throw error
        })
      }
    })

    cases({api, adminHeaders, storeHeaders})
  })
}
