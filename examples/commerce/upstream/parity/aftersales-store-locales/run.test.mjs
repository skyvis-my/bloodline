import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {before, describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The pinned bodies reach the store module through the container, so the runner hands them an
// HTTP view of the same two calls. Medusa's updateStores patch and this POST /admin/stores/{id}
// body carry exactly the supported_locales key, which is the only field either case writes.
const Modules = {STORE: "store"}
const LABELS = {"en-US": "English (United States)", "fr-FR": "French (France)",
  "de-DE": "German (Germany)"}
const SPEAKING = Object.keys(LABELS).map(locale_code => ({locale_code}))

for (const {name, api, adminHeaders} of directories()) {
  const market = name === "market"
  let storeId
  // The reference server takes no shopper credential on this route, so the store client is
  // built per server rather than read off the fixture.
  const storeHeaders = {headers: market ? {Authorization: "Bearer alice"} : {}}

  const admin = async (path, body) => {
    const headers = {...adminHeaders.headers, "Idempotency-Key": randomUUID()}
    const {data} = body === undefined ? await api.get("/admin/" + path, adminHeaders)
      : await api.post("/admin/" + path, body, {...adminHeaders, headers})
    return data
  }

  const storeModule = {
    // Medusa selects the default store with take 1 and no filter. The admin list is the
    // nearest HTTP equivalent and both servers order it by id.
    listStores: async () => {
      const {stores} = await admin("stores")
      if (!stores?.length) throw new Error(name + " serves no store to configure")
      return [stores[0]]
    },
    updateStores: async (id, payload) => {
      assert.deepEqual(Object.keys(payload), ["supported_locales"])
      const {store} = await admin("stores/" + id, payload)
      return store ?? {id}
    },
  }
  const appContainer = {resolve: key => {
    if (key !== Modules.STORE) throw new Error("Unknown module")
    return storeModule
  }}

  describe(name + " Store locales", () => {
    before(async () => {
      // The storefront key is the only gate on GET /store/locales, and market answers it with
      // the key id where the reference server answers with the issued token.
      const {api_key} = await admin("api-keys", {title: "Aftersales store locales",
        type: "publishable"})
      assert.ok(api_key?.id, name + " issued no publishable key")
      storeHeaders.headers["x-publishable-api-key"] = market ? api_key.id : api_key.token

      // Medusa seeds the locale catalog at boot. Market only names the tags its tenant
      // registered, so each code the pinned body asks for is filed before the store speaks it.
      for (const [locale, label] of Object.entries(LABELS)) {
        const known = await api.get("/admin/locales/" + locale,
          {...adminHeaders, validateStatus: status => status === 200 || status === 404})
        if (known.status === 404) await admin("locales", {locale, name: label})
      }
      storeId = (await storeModule.listStores())[0].id
      await storeModule.updateStores(storeId, {supported_locales: SPEAKING})    })

    cases({api, storeHeaders, appContainer, Modules})
  })
}
