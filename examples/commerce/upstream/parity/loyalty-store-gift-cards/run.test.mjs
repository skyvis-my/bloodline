// Host for the pinned loyalty/store/gift-cards.spec.ts contract: 3 upstream bodies, byte for byte
// in ./cases.mjs, sliced by ./ranges.json. The blocks mint their own card through the Admin API, so
// this runner only owes the publishable key and the store header the upstream beforeAll built.
import {after, before, describe} from "node:test"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for (const subject of directories()) {
  const {api, name, adminHeaders} = subject
  const market = name === "market"
  const run = randomUUID().slice(0, 8)

  describe(name + " loyalty store gift cards", () => {
    const storeHeaders = {headers: market ? {Authorization: "Bearer alice"} : {}}
    const created = []
    const admin = async (path, body) => (await api.post("/admin/" + path, body, adminHeaders)).data

    before(async () => {
      const channel = await admin("sales-channels", {name: "Loyalty gift " + run})
      created.push(["sales-channels", (channel.sales_channel ?? channel.channel).id])
      const {api_key} = await admin("api-keys", {title: "Loyalty gift " + run, type: "publishable"})
      created.push(["api-keys", api_key.id])
      await admin("api-keys/" + api_key.id + "/sales-channels", {add: [created[0][1]]})
      storeHeaders.headers["x-publishable-api-key"] = market ? api_key.id : api_key.token
      if (market) return
      const credentials = {email: "gift-" + run + "@example.test", password: randomUUID()}
      const signup = await api.post("/auth/customer/emailpass/register", credentials)
      const joined = await api.post("/store/customers", {email: credentials.email}, {
        headers: {...storeHeaders.headers, Authorization: "Bearer " + signup.data.token},
      })
      const signedIn = await api.post("/auth/customer/emailpass", credentials)
      storeHeaders.headers.Authorization = "Bearer " + signedIn.data.token
      created.push(["customers/" + joined.data.customer.id, ""])
    })

    after(async () => {
      for (const [path, id] of created.reverse()) {
        if (!id) continue
        await api.delete("/admin/" + path + "/" + id, {
          ...adminHeaders, validateStatus: status => status < 300 || status === 404 || status === 409,
        })
      }
    })

    cases({api, name, adminHeaders, storeHeaders})
  })
}
