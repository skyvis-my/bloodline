import {afterEach, beforeEach} from "node:test"
import assert from "node:assert/strict"
import {expect} from "expect"

const customerPath = "/admin/customers"
const groupPath = "/admin/customer-groups"

// Reuse the native seed to keep the pinned four-customer list exact.
export function customerFixture(api, adminHeaders, native) {
  const customers = [{}, {}, {}, {}]
  const [customer1, customer2, customer3] = customers
  const seededIds = native ? ["alice", "bob"] : []
  const originalEmails = new Map()
  const originalAddresses = new Map()
  const created = []

  api.interceptors.response.use(response => {
    const {method, url} = response.config
    if (method === "post" && url === customerPath) {
      created.push(customerPath + "/" + response.data.customer.id)
    } else if (method === "post" && url === groupPath) {
      created.push(groupPath + "/" + response.data.customer_group.id)
    }
    return response
  })

  beforeEach(async () => {
    expect.setState({assertionCalls: 0, expectedAssertionsNumber: null})
    for (const [index, customer] of customers.entries()) {
      const id = seededIds[index]
      const path = id ? `${customerPath}/${id}` : customerPath
      if (id) {
        const {data} = await api.get(`${path}?fields=*addresses`, adminHeaders)
        originalEmails.set(id, data.customer.email)
        originalAddresses.set(id, new Set(data.customer.addresses.map(address => address.id)))
      }
      const {data} = await api.post(path, {email: `test${index + 1}@email.com`}, adminHeaders)
      Object.assign(customer, data.customer)
      assert.ok(customer.id)
    }
  })
  afterEach(async () => {
    const failures = expect.extractExpectedAssertionsErrors()
    while (created.length) await api.delete(created.pop(), adminHeaders)
    for (const [id, email] of originalEmails) {
      const path = `${customerPath}/${id}`
      const {data} = await api.get(`${path}?fields=*addresses`, adminHeaders)
      for (const address of data.customer.addresses) {
        if (!originalAddresses.get(id).has(address.id)) {
          await api.delete(`${path}/addresses/${address.id}`, adminHeaders)
        }
      }
      await api.post(path, {email}, adminHeaders)
    }
    originalEmails.clear()
    originalAddresses.clear()
    if (failures.length) throw failures[0].error
  })

  return {api, adminHeaders, customer1, customer2, customer3, customer4: customers[3]}
}
