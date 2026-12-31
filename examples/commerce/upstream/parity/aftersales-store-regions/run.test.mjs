import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {before, describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The pinned body links a provider through the remote link module, which no server exposes over
// HTTP. Both servers accept the same link as a payment_providers patch on the region, so the
// runner hands the case a remoteLink that posts that patch and nothing else: one region, one
// provider, no other field. The seeded region would carry the default provider out of the box,
// so the fixture files a region of its own to keep the case's opening empty list honest.
const Modules = {REGION: "region", PAYMENT: "payment"}
const ContainerRegistrationKeys = {REMOTE_LINK: "remoteLink"}
const PROVIDER = "pp_system_default"

for (const {name, api, adminHeaders} of directories()) {
  const market = name === "market"
  const region = {}
  // The reference server takes no shopper credential on this route, so the store client is
  // built per server rather than read off the fixture.
  const storeHeaders = {headers: market ? {Authorization: "Bearer alice"} : {}}

  const admin = async (path, body) => {
    const headers = {...adminHeaders.headers, "Idempotency-Key": randomUUID()}
    const {data} = await api.post("/admin/" + path, body, {...adminHeaders, headers})
    return data
  }

  const remoteLink = {
    create: async links => {
      assert.equal(links.length, 1)
      const [link] = links
      assert.deepEqual(link[Modules.REGION], {region_id: region.id})
      assert.deepEqual(link[Modules.PAYMENT], {payment_provider_id: PROVIDER})
      await admin("regions/" + region.id, {payment_providers: [PROVIDER]})
    },
  }
  const container = {resolve: key => {
    if (key !== ContainerRegistrationKeys.REMOTE_LINK) throw new Error("Unknown module")
    return remoteLink
  }}

  describe(name + " Store region providers", () => {
    before(async () => {
      const {api_key} = await admin("api-keys", {title: "Aftersales store regions",
        type: "publishable"})
      assert.ok(api_key?.id, name + " issued no publishable key")
      storeHeaders.headers["x-publishable-api-key"] = market ? api_key.id : api_key.token

      const id = "aftersales-" + randomUUID()
      Object.assign(region, (await admin("regions", market
        ? {id, name: "Aftersales US", country: "us", currency: "usd", tax_bps: 0}
        : {name: "Aftersales US", currency_code: "usd", countries: ["us"]})).region)
      assert.equal(region.id, id)
    })

    cases({api, storeHeaders, container, Modules, ContainerRegistrationKeys, region})
  })
}
