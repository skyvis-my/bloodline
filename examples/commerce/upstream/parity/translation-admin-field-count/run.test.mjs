import {after, before, beforeEach, describe} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const locales = ["en-US","fr-FR","de-DE"]
const labels = {"en-US":"English (United States)","de-DE":"German (Germany)","fr-FR":"French (France)"}

// The original suite opens by deleting every translation setting, so each body below files the one
// row it asserts against. Upstream then restores its snapshot per case; the clear here retires the
// settings rows and the translation records the case created, and re-registers the locales.
async function filed({api,adminHeaders}) {
  const {data} = await api.get("/admin/translations/settings",adminHeaders)
  return Object.values(data.translation_settings ?? {})
}

async function configure(server) {
  const {api,adminHeaders} = server
  for (const locale of locales) {
    const known = await api.get("/admin/locales/"+locale,
      {...adminHeaders,validateStatus:status=>status===200||status===404})
    if (known.status===404) await api.post("/admin/locales",{locale,name:labels[locale]},adminHeaders)
  }
  const listed = await api.get("/admin/stores",adminHeaders)
  const store = listed.data.stores[0] ??
    (await api.post("/admin/stores",
      {id:"primary",name:"Primary",country:"us",currency:"usd",active:true},adminHeaders)).data.store
  await api.post("/admin/stores/"+store.id,
    {supported_locales:locales.map(locale_code => ({locale_code}))},adminHeaders)
  const snapshot = await filed(server)
  const ids = snapshot.map(({id}) => id)
  if (ids.length) await api.post("/admin/translations/settings/batch",{delete:ids},adminHeaders)
  server.restore = snapshot
}

async function clear(server) {
  const {api,adminHeaders} = server
  const {data} = await api.get("/admin/translations?limit=100",adminHeaders)
  const ids = (data.translations ?? []).map(({id}) => id)
  if (ids.length) await api.post("/admin/translations/batch",{delete:ids},adminHeaders)
  const kept = await filed(server)
  const retired = kept.map(({id}) => id)
  if (retired.length) await api.post("/admin/translations/settings/batch",{delete:retired},adminHeaders)
}

// The bodies read the persisted column through the translation module service. The paired harness has
// no container, so the bridge reads the same column the settings batch is supposed to keep in sync
// from the list route, addressed by the id the batch response handed back.
async function retrieve({api,adminHeaders},id) {
  const {data} = await api.get("/admin/translations?limit=100",adminHeaders)
  const row = (data.translations ?? []).find((entry) => entry.id === id)
  assert.ok(row,"no translation record for "+id)
  return row
}

for (const server of directories()) describe(server.name+" Admin Translation Field Count API", () => {
  before(async () => configure(server))
  beforeEach(async () => clear(server))
  after(async () => {
    await clear(server)
    if (server.restore?.length) await server.api.post("/admin/translations/settings/batch",
      {create:server.restore.map(({entity_type,fields,is_active}) => ({entity_type,fields,is_active}))},
      server.adminHeaders)
  })
  cases({api:server.api,adminHeaders:server.adminHeaders,
    translationModuleService:{retrieveTranslation:(id) => retrieve(server,id)}})
})
