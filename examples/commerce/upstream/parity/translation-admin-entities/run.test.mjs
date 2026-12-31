import {after, before, beforeEach, describe} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const locales = ["en-US","fr-FR","de-DE"]
const labels = {"en-US":"English (United States)","de-DE":"German (Germany)","fr-FR":"French (France)"}

// The translatable document Medusa's translation loader files at boot from the DML. The entities
// route reads the filed row for its field list, so a kind with no row answers empty on both servers.
const defaults = {
  product:["title","subtitle","description","material"],
  product_variant:["title","material"],
}

const Modules = {PRODUCT:"product", ORDER:"order", TRANSLATION:"translation"}

async function store({api,adminHeaders}) {
  const listed = await api.get("/admin/stores",adminHeaders)
  if (listed.data.stores.length) return listed.data.stores[0]
  return (await api.post("/admin/stores",
    {id:"primary",name:"Primary",country:"us",currency:"usd",active:true},adminHeaders)).data.store
}

// The filed document, as the route reports it: entity type, id, field lists and standing.
async function settings({api,adminHeaders}) {
  const {data} = await api.get("/admin/translations/settings",adminHeaders)
  return data.translation_settings ?? {}
}

async function configure(server) {
  const {api,adminHeaders} = server
  for (const locale of locales) {
    const known = await api.get("/admin/locales/"+locale,
      {...adminHeaders,validateStatus:status=>status===200||status===404})
    if (known.status===404) await api.post("/admin/locales",{locale,name:labels[locale]},adminHeaders)
  }
  const {id} = await store(server)
  await api.post("/admin/stores/"+id,
    {supported_locales:locales.map(locale_code => ({locale_code}))},adminHeaders)
  await file(server)
}

// Re-files the default document. The inactive-settings body leaves product deactivated behind it, and
// upstream's snapshot would have undone that before the next case.
async function file(server) {
  const filed = await settings(server)
  const create = []
  const update = []
  for (const [entity_type,fields] of Object.entries(defaults)) {
    const same = rows => (rows ?? []).length === fields.length && fields.every(field => rows.includes(field))
    if (!(entity_type in filed)) create.push({entity_type,fields,is_active:true})
    else if (!same(filed[entity_type].fields) || !filed[entity_type].is_active)
      update.push({id:filed[entity_type].id,fields,is_active:true})
  }
  if (create.length || update.length)
    await server.api.post("/admin/translations/settings/batch",{create,update},server.adminHeaders)
}

async function clear(server) {
  const {api,adminHeaders} = server
  for (const id of server.made.splice(0)) await api.delete("/admin/products/"+id,adminHeaders)
  const {data} = await api.get("/admin/translations?limit=100",adminHeaders)
  const ids = (data.translations ?? []).map(({id}) => id)
  if (ids.length) await api.post("/admin/translations/batch",{delete:ids},adminHeaders)
  await file(server)
}

// The bodies seed through the product and order modules and deactivate one setting through the
// translation module. Each bridge reaches the same state over Admin and returns the rows the
// assertions index, so nothing in ./cases.mjs is rewritten.
function container(server) {
  const {api,adminHeaders} = server
  const record = async (path,body) => {
    const {data} = await api.post(path,body,adminHeaders)
    return data.product ?? data.variant ?? data.order ?? data
  }
  const product = {async createProducts(bodies) {
    const made = []
    for (const {variants = [],...row} of bodies) {
      const created = await record("/admin/products",row)
      assert.ok(created.id,"the product create returned no id")
      if (variants.length && !(created.variants ?? []).length)
        created.variants = await Promise.all(variants.map(
          variant => record("/admin/products/"+created.id+"/variants",variant)))
      made.push(created.id)
      server.made.push(created.id)
    }
    return made
  }}
  return {resolve(module) {
    if (module === Modules.PRODUCT) return product
    if (module === Modules.ORDER) return {async createOrders(bodies) {
      const made = []
      for (const order of bodies) {
        const created = await record("/admin/orders",order)
        assert.ok(created.id,"the order create returned no id")
        made.push(created.id)
        server.made.push(created.id)
      }
      return made
    }}
    assert.equal(module,Modules.TRANSLATION,"unexpected module: "+module)
    return {
      async listTranslationSettings(filter) {
        const filed = await settings(server)
        return Object.entries(filed)
          .filter(([entity_type]) => !filter?.entity_type || entity_type === filter.entity_type)
          .map(([entity_type,row]) => ({id:row.id,entity_type,fields:row.fields,
            is_active:row.is_active}))
      },
      async updateTranslationSettings(input) {
        const {id,...carried} = input
        const entry = Object.fromEntries(Object.entries({id,...carried})
          .filter(([,value]) => value !== undefined))
        await api.post("/admin/translations/settings/batch",{update:[entry]},adminHeaders)
      },
    }
  }}
}

for (const server of directories()) describe(server.name+" Admin Translation Entities API", () => {
  server.made = []
  before(async () => configure(server))
  beforeEach(async () => clear(server))
  after(async () => clear(server))
  cases({api:server.api,adminHeaders:server.adminHeaders,
    appContainer:container(server),Modules})
})
