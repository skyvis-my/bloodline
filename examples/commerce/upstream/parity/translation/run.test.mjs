import {before, beforeEach, describe} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const locales = ["en-US","fr-FR","de-DE"]
const labels = {"en-US":"English (United States)","de-DE":"German (Germany)","fr-FR":"French (France)"}

async function store({name,api,adminHeaders}) {
  const listed = await api.get("/admin/stores",adminHeaders)
  if (listed.data.stores.length) return listed.data.stores[0]
  assert.equal(name,"market","the reference server seeds a store")
  return (await api.post("/admin/stores",
    {id:"primary",name:"Primary",country:"us",currency:"usd",active:true},adminHeaders)).data.store
}

// The upstream beforeAll accepts the three locales the spec writes translations in.
async function configure(server) {
  const {name,api,adminHeaders} = server
  if (name === "market") {
    for (const locale of locales) {
      const existing = await api.get("/admin/locales/"+locale,
        {...adminHeaders,validateStatus:status=>status===200||status===404})
      if (existing.status===404) await api.post("/admin/locales",{locale,name:labels[locale]},adminHeaders)
    }
  }
  const {id} = await store(server)
  await api.post("/admin/stores/"+id,
    {supported_locales:locales.map(locale_code => ({locale_code}))},adminHeaders)
}

// Upstream restores its database snapshot before every case. The public batch and
// detail endpoints retire the rows each case creates so the counts stay original.
async function clear({api,adminHeaders}) {
  const {data} = await api.get("/admin/translations?limit=100",adminHeaders)
  const ids = (data.translations ?? []).map(({id}) => id)
  if (ids.length) await api.post("/admin/translations/batch",{delete:ids},adminHeaders)
}

for (const server of directories()) describe(server.name+" Admin Translation API", () => {
  before(async () => configure(server))
  beforeEach(async () => clear(server))
  cases(server)
})
