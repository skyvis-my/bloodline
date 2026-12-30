// Exercise the pinned HTTP bodies with the native host's public fixture identities.
// Only setup calls differ from the reference server.
import {before, describe} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../currency/currency-fixture.mjs"
import {cases as locales} from "../store/store-locales.mjs"
import {cases as customers} from "../store/store-customers.mjs"
import {cases as regions} from "../regions/region.mjs"

const [{api, adminHeaders}] = directories()
const storeHeaders = {headers: {Authorization: "Bearer alice"}}

describe("native Store customers", () => {
  customers({api, storeHeaders: {headers: {}}, async createAuthenticatedCustomer() {
    const jwt = "newbie"
    const {data} = await api.post("/store/customers",
      {email:"tony@start.com", first_name:"John", last_name:"Doe", metadata:{}},
      {headers: {Authorization: "Bearer "+jwt}})
    return {customer: data.customer, jwt}
  }})
})

describe("native Store regions", () => {
  const region = {}
  before(async () => {
    const {data} = await api.post("/admin/regions", {name:"United Kingdom", currency_code:"gbp"}, adminHeaders)
    Object.assign(region, data.region)
  })
  regions({api, adminHeaders, storeHeaders, region})
})

describe("native Store locales", () => {
  const registry = {
    listStores: async () => (await api.get("/admin/stores",adminHeaders)).data.stores,
    updateStores: async (id,patch) => (await api.post("/admin/stores/"+id,patch,adminHeaders)).data.store
  }
  before(async () => {
    const [store] = await registry.listStores()
    for (const locale of ["fr-FR","de-DE"]) {
      await api.post("/admin/locales", {locale}, adminHeaders)
    }
    await registry.updateStores(store.id, {
      supported_locales: ["en-US","fr-FR","de-DE"].map(locale_code => ({locale_code}))
    })
  })
  locales({api,storeHeaders,appContainer: {resolve(service) {
    assert.equal(service, "store")
    return registry
  }}})
})
