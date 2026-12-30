import {after, describe} from "node:test"
import {customerFixture} from "../customers/fixture.mjs"
import {directories} from "../currency/currency-fixture.mjs"
import {cases as customerCases} from "../customers/customers.mjs"
import {groups} from "../customers/group-fixture.mjs"

const {api, adminHeaders} = directories()[0]
const customerPath = "/admin/customers"

describe("native Admin customers", () => {
  customerCases(customerFixture(api, adminHeaders, true))
})

describe("native Admin customer groups", () => {
  // The secondary tenant has no seeded groups, so unfiltered group counts stay exact.
  const groupApi = directories()[0].api
  const headers = {headers: {Authorization: "Bearer second-admin"}}
  const customers = []
  groupApi.interceptors.response.use(response => {
    if (response.config.method === "post" && response.config.url === customerPath) {
      customers.push(customerPath + "/" + response.data.customer.id)
    }
    return response
  })
  after(async () => {
    while (customers.length) await groupApi.delete(customers.pop(), headers)
  })
  groups("native", groupApi, headers)
})
