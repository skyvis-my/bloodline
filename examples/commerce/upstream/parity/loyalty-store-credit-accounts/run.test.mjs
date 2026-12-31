// Host for the pinned loyalty/store/store-credit-accounts.spec.ts contract: 5 upstream bodies, byte
// for byte in ./cases.mjs, sliced by ./ranges.json. Upstream seeds two registered customers and one
// account each in beforeAll, then reaches the store_credit container to source the claim case without
// HTTP. seed() rebuilds those bindings over the Admin API and getContainer() stands in for the module
// resolve, so the assertions themselves stay untouched on both servers.
import {after, describe} from "node:test"
import {randomUUID} from "node:crypto"
import ranges from "./ranges.json" with {type: "json"}
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for (const subject of directories()) {
  const {api, name, adminHeaders} = subject
  const market = name === "market"
  const run = randomUUID().slice(0, 8)

  describe(name + " loyalty store credit accounts", () => {
    const created = []
    const admin = async (path, body) => (await api.post("/admin/" + path, body, adminHeaders)).data

    async function register(email) {
      if (market) {
        const jwt = email.startsWith("initial") ? "alice" : "bob"
        const headers = {headers: {...base.headers, Authorization: "Bearer " + jwt}}
        const known = await api.get("/store/customers/me", {
          ...headers, validateStatus: status => status === 200 || status === 404,
        })
        const customer = known.status === 200 ? known.data.customer
          : (await api.post("/store/customers", {email}, headers)).data.customer
        return {customer, jwt}
      }
      const credentials = {email, password: randomUUID()}
      const signup = await api.post("/auth/customer/emailpass/register", credentials)
      const {data} = await api.post("/store/customers", {email}, {
        headers: {...base.headers, Authorization: "Bearer " + signup.data.token},
      })
      const signedIn = await api.post("/auth/customer/emailpass", credentials)
      return {customer: data.customer, jwt: signedIn.data.token}
    }

    const base = {headers: {}}

    async function seed() {
      const channel = await admin("sales-channels", {name: "Loyalty credit " + run})
      created.push(["sales-channels", (channel.sales_channel ?? channel.channel).id])
      const {api_key} = await admin("api-keys", {title: "Loyalty credit " + run, type: "publishable"})
      created.push(["api-keys", api_key.id])
      await admin("api-keys/" + api_key.id + "/sales-channels", {add: [created[0][1]]})
      base.headers["x-publishable-api-key"] = market ? api_key.id : api_key.token

      const first = await register("initial-" + run + "@customer.com")
      const second = await register("invited-" + run + "@customer.com")
      const storeHeaders = {headers: {...base.headers, Authorization: "Bearer " + first.jwt}}
      const storeHeaders2 = {headers: {...base.headers, Authorization: "Bearer " + second.jwt}}
      const account = async (customer) => (await api.post("/admin/store-credit-accounts",
        {currency_code: "usd", customer_id: customer.id}, adminHeaders)).data.store_credit_account
      return {customer: first.customer, customer2: second.customer, storeHeaders, storeHeaders2,
        storeCreditAccount: await account(first.customer),
        storeCreditAccount2: await account(second.customer)}
    }

    function getContainer() {
      return {resolve: (module) => {
        if (module !== "store_credit") throw new Error("unresolved module " + module)
        return {
          createStoreCreditAccounts: async ([row]) => {
            const {store_credit_account} = await admin("store-credit-accounts", row)
            created.push(["store-credit-accounts/" + store_credit_account.id, "x"])
            return [store_credit_account]
          },
          creditAccounts: async ([row]) => {
            await admin("store-credit-accounts/" + row.account_id + "/credit",
              {amount: row.amount, reference: row.reference, reference_id: row.reference_id})
          },
        }
      }}
    }

    after(async () => {
      for (const [path, id] of created.reverse()) {
        if (id !== "x") continue
        await api.delete("/admin/" + path.slice(0, path.lastIndexOf("/")), {
          ...adminHeaders, validateStatus: status => status < 300 || status === 404 || status === 409,
        })
      }
    })

    cases({api, name, adminHeaders, getContainer, seed, ranges})
  })
}
