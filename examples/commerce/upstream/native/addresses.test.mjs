import {afterEach, before, describe} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../currency/currency-fixture.mjs"
import {cases} from "./addresses.mjs"

const {api} = directories()[0]
const profile = "/store/customers/me"
const addressBook = profile + "/addresses"
const headers = token => ({headers: {Authorization: `Bearer ${token}`}})

describe("native Store customer addresses", () => {
  const tokens = new Map()
  const created = []
  let customer
  let otherCustomer

  async function readCustomer(token) {
    const {data} = await api.get(profile, headers(token))
    return data.customer
  }

  before(async () => {
    customer = await readCustomer("alice")
    otherCustomer = await readCustomer("bob")
    assert.equal(customer.addresses.length, 0, "Address cases require the fresh Alice fixture")
    tokens.set(customer.id, "alice")
    tokens.set(otherCustomer.id, "bob")
  })

  afterEach(async () => {
    while (created.length) {
      const {id, token} = created.pop()
      await api.delete(`${addressBook}/${id}`, {
        ...headers(token), validateStatus: status => status === 200 || status === 404,
      })
    }
  })

  cases({
    api,
    storeHeaders: {headers: {}},
    async createAuthenticatedCustomer() {
      return {customer, jwt: "alice"}
    },
    customerModuleService: {
      async createCustomers() {
        return otherCustomer
      },
      async retrieveCustomer(id) {
        return readCustomer(tokens.get(id))
      },
      async createCustomerAddresses({customer_id, ...address}) {
        const token = tokens.get(customer_id)
        assert.ok(token)
        const {addresses} = await readCustomer(token)
        const known = new Set(addresses.map(row => row.id))
        const {data} = await api.post(addressBook, address, headers(token))
        const saved = data.customer.addresses.find(row => !known.has(row.id))
        assert.ok(saved)
        created.push({id: saved.id, token})
        return saved
      },
    },
  })
})
