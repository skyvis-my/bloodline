// Native Admin customer metadata: what POST /admin/customers/:id does to a metadata block — a repeated
// key overwrites, an omitted key survives, an empty string retires the key — and the profile update that
// leaves the block intact.
//
// Market only, like the rest of native/: directories()[0] is the native server at MARKET_BASE with the
// demo admin bearer; the reference Medusa server at index 1 is never used. Both legs are therefore staff
// calls as Bearer admin (examples/commerce/storefront/auth.blood:8); the bearer map is closed, so there is
// no `owner` token and no mintable shopper for an Admin-only slice.
//
// Both bodies are reused unchanged from ./customer-metadata-cases.mjs, the pinned
// integration-tests/http/__tests__/customer/admin/customer.spec.ts:240-282 and :213-238 of Medusa v2.25.6
// (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9, recorded in ../../sources.json and verified by
// ./source-check.mjs in this folder).
//
// Locally authored: the customer3 shim and teardown below, nothing else. The pinned bodies read
// customer3.id when the request is built, so a mutable row refilled in beforeEach keeps the two bodies
// order-independent exactly as ../../customers/fixture.mjs:27 does for the four Admin customers: the
// record the first body renames to new@email.com is deleted in teardown instead of being inherited by the
// second body, and the host-subject map cannot mint a substitute shopper.
import {afterEach, beforeEach, describe} from "node:test"
import assert from "node:assert/strict"
import {expect} from "expect"
import {native} from "./fixture.mjs"
import {cases as customerMetadata} from "./customer-metadata-cases.mjs"

const {api, adminHeaders} = native()
const customerPath = "/admin/customers"

describe("native Admin customer metadata", () => {
  const created = []
  const customer3 = {}

  // Same capture rule as ../../customers/fixture.mjs:17. The pinned bodies address
  // /admin/customers/<id>, a different url, so only the setup POSTs below are recorded for deletion.
  api.interceptors.response.use(response => {
    const {method, url} = response.config
    if (method === "post" && url === customerPath) {
      created.push(customerPath + "/" + response.data.customer.id)
    }
    return response
  })

  beforeEach(async () => {
    expect.setState({assertionCalls: 0, expectedAssertionsNumber: null})
    const {data} = await api.post(customerPath, {email: "test3@email.com"}, adminHeaders)
    Object.assign(customer3, data.customer)
    assert.ok(customer3.id)
  })

  afterEach(async () => {
    const failures = expect.extractExpectedAssertionsErrors()
    while (created.length) await api.delete(created.pop(), adminHeaders)
    if (failures.length) throw failures[0].error
  })

  customerMetadata({api, adminHeaders, customer3})
})
