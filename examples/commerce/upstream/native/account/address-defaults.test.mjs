// Native Store address defaults: which row carries is_default_billing and is_default_shipping after a
// create, after a second row claims one of them, and after an update promotes the default onto another
// row — plus the rejection of a request body that is not in the native field spelling.
//
// Market only, like the rest of native/: directories()[0] is the native server at MARKET_BASE with the
// demo admin bearer; the reference Medusa server at index 1 is never used. This slice is Store-only, so
// every call is a shopper bearer (Bearer alice, examples/commerce/storefront/auth.blood:6); the admin
// subject used by ./customer-metadata.test.mjs is Bearer admin, not owner, and the closed map cannot mint
// another shopper.
//
// Reuse only for the four delete/update bodies: they come unchanged from ../addresses.mjs, whose region is
// byte-identical to integration-tests/modules/__tests__/customer/store/delete-customer-address.spec.ts:35-68
// and :70-94 and update-customer-address.spec.ts:35-69 and :71-100 of Medusa v2.25.6 (commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9, recorded in ../addresses.json and counted separately from the
// confirmed HTTP coverage at ../../../guides/STORE_PARITY.md:43). ./source-check.mjs in this folder pins only
// the ./​-cases.mjs slices, so ../addresses.mjs stays verified by ../addresses.json rather than by it.
//
// Locally authored: the three default bodies below. The pinned commit ships no Store address case for
// defaults at all — default_billing appears only in its Admin address specs — so nothing upstream can be
// pinned for this ask, and the dep shape, the saved-row read-back and the teardown are copied from
// ../addresses.test.mjs because the Store routes return no address id of their own.
//
// Native keys these flags is_default_billing / is_default_shipping, not the upstream default_billing
// spelling, and promoting one clears it on the customer's other rows under a customer lock
// (examples/commerce/native/sql/61_addresses.sql:120-123 for the key allow-list, :160-170 for the
// reassignment). Sharing Bearer alice with ../addresses.test.mjs is safe only because both suites delete
// every address they create; a leftover row breaks the zero-address guard below, not the assertions.
import {afterEach, before, describe, it} from "node:test"
import assert from "node:assert/strict"
import {expect} from "expect"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases as addressBook} from "../addresses.mjs"

const {api} = directories()[0]
const profile = "/store/customers/me"
const addressPath = profile + "/addresses"
const headers = token => ({headers: {Authorization: `Bearer ${token}`}})
const owner = "alice"
const other = "bob"
const row = (first_name, last_name, address_1, defaults) =>
  ({first_name, last_name, address_1, city:"Brooklyn", postal_code:"11201", country_code:"us", ...defaults})

describe("native Store customer address defaults", () => {
  const tokens = new Map()
  const created = []
  let customer

  async function readCustomer(token) {
    const {data} = await api.get(profile, headers(token))
    return data.customer
  }

  async function createCustomerAddresses({customer_id, ...address}) {
    const token = tokens.get(customer_id)
    assert.ok(token)
    const {addresses} = await readCustomer(token)
    const known = new Set(addresses.map(saved => saved.id))
    const {data} = await api.post(addressPath, address, headers(token))
    const saved = data.customer.addresses.find(address => !known.has(address.id))
    assert.ok(saved)
    created.push({id: saved.id, token})
    return saved
  }

  const add = address => createCustomerAddresses({customer_id: customer.id, ...address})
  const listed = async () => (await api.get(addressPath, headers(owner))).data.addresses
  const flagRows = (rows, key) => rows.filter(saved => saved[key]).map(saved => saved.id)
  const refused = async call => (await call.catch(error => error.response ?? {status: 0})).status

  before(async () => {
    customer = await readCustomer(owner)
    assert.equal(customer.addresses.length, 0, "Default cases require the fresh Alice fixture")
    tokens.set(customer.id, owner)
    tokens.set((await readCustomer(other)).id, other)
  })

  afterEach(async () => {
    while (created.length) {
      const {id, token} = created.pop()
      await api.delete(`${addressPath}/${id}`, {
        ...headers(token), validateStatus: status => status === 200 || status === 404,
      })
    }
  })

  addressBook({
    api,
    storeHeaders: {headers: {}},
    async createAuthenticatedCustomer() {
      return {customer, jwt: owner}
    },
    customerModuleService: {
      async createCustomers() {
        return readCustomer(other)
      },
      async retrieveCustomer(id) {
        return readCustomer(tokens.get(id))
      },
      createCustomerAddresses,
    },
  })

  it("keeps one default billing and one default shipping address per shopper", async () => {
    const first = await add(row("Tony", "Stark", "1 Main Street",
      {is_default_billing: true, is_default_shipping: true}))
    expect(first.is_default_billing).toEqual(true)
    expect(first.is_default_shipping).toEqual(true)

    const second = await add(row("Pepper", "Potts", "2 Side Street", {is_default_billing: true}))

    const rows = await listed()
    expect(rows).toHaveLength(2)
    expect(rows.find(saved => saved.id === second.id)).toEqual(expect.objectContaining({
      is_default_billing: true, is_default_shipping: false,
    }))
    expect(rows.find(saved => saved.id === first.id)).toEqual(expect.objectContaining({
      is_default_billing: false, is_default_shipping: true,
    }))
    expect(flagRows(rows, "is_default_billing")).toEqual([second.id])
    expect(flagRows(rows, "is_default_shipping")).toEqual([first.id])
  })

  it("moves a promoted default onto an existing row without touching the other kind", async () => {
    const billing = await add(row("Harley", "Keener", "3 Bank Street", {is_default_billing: true}))
    const shipping = await add(row("Pepper", "Potts", "4 Bank Street", {is_default_shipping: true}))
    expect(flagRows(await listed(), "is_default_billing")).toEqual([billing.id])
    expect(flagRows(await listed(), "is_default_shipping")).toEqual([shipping.id])

    const response = await api.post(`${addressPath}/${shipping.id}`,
      {is_default_billing: true}, headers(owner))

    expect(response.status).toEqual(200)
    expect(response.data.customer.addresses.find(saved => saved.id === shipping.id))
      .toEqual(expect.objectContaining({
        is_default_billing: true, is_default_shipping: true, first_name: "Pepper",
      }))
    expect(response.data.customer.addresses.find(saved => saved.id === billing.id))
      .toEqual(expect.objectContaining({is_default_billing: false, is_default_shipping: false}))

    const rows = await listed()
    expect(flagRows(rows, "is_default_billing")).toEqual([shipping.id])
    expect(flagRows(rows, "is_default_shipping")).toEqual([shipping.id])
  })

  it("refuses a default written in the upstream field spelling", async () => {
    const saved = await add(row("Tony", "Stark", "5 Main Street", {is_default_billing: true}))
    const known = new Set((await listed()).map(address => address.id))

    expect(await refused(api.post(`${addressPath}/${saved.id}`, {default_billing: false},
      headers(owner)))).toEqual(400)
    expect(await refused(api.post(addressPath,
      row("Jane", "Doe", "6 Main Street", {default_shipping: true}), headers(owner)))).toEqual(400)

    // Reconciled before the count so a native server that accepts the spelling hands the row to
    // teardown instead of leaking it into the address book ../addresses.test.mjs also reads.
    for (const address of await listed()) {
      if (!known.has(address.id)) created.push({id: address.id, token: owner})
    }

    const rows = await listed()
    expect(rows).toHaveLength(1)
    expect(rows[0]).toEqual(expect.objectContaining({
      id: saved.id, is_default_billing: true, is_default_shipping: false,
    }))
  })
})
