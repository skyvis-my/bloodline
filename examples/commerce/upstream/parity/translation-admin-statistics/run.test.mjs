import {after, before, beforeEach, describe} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const locales = ["en-US","fr-FR","de-DE"]
const labels = {"en-US":"English (United States)","de-DE":"German (Germany)","fr-FR":"French (France)"}

// The translatable document Medusa's translation loader files at boot from the DML
// (.translatable() members of Product and ProductVariant). The reference server already holds it;
// the native server files no settings rows, so before() upserts the same document through Admin.
// Every expected count in ./cases.mjs is entities x these fields x locales.
const defaults = {
  product:["title","subtitle","description","material"],
  product_variant:["title","material"],
}

// Same identifiers the pinned bodies resolve against the Medusa container.
const Modules = {PRODUCT:"product", ORDER:"order", TRANSLATION:"translation"}

async function store({api,adminHeaders}) {
  const listed = await api.get("/admin/stores",adminHeaders)
  if (listed.data.stores.length) return listed.data.stores[0]
  return (await api.post("/admin/stores",
    {id:"primary",name:"Primary",country:"us",currency:"usd",active:true},adminHeaders)).data.store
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
  const {data} = await api.get("/admin/translations/settings",adminHeaders)
  const filed = data.translation_settings ?? {}
  const create = []
  const update = []
  for (const [entity_type,fields] of Object.entries(defaults)) {
    const same = rows => (rows ?? []).length === fields.length && fields.every(field => rows.includes(field))
    if (!(entity_type in filed)) create.push({entity_type,fields,is_active:true})
    else if (!same(filed[entity_type].fields) || !filed[entity_type].is_active)
      update.push({id:filed[entity_type].id,entity_type,fields,is_active:true})
  }
  if (create.length || update.length)
    await api.post("/admin/translations/settings/batch",{create,update},adminHeaders)
}

// Upstream snapshots the database before every body, so each case is the only writer of the rows
// the counts below read. The suite retires its own products and translations to reproduce that.
async function clear(server) {
  const {api,adminHeaders} = server
  for (const id of server.made.splice(0)) await api.delete("/admin/products/"+id,adminHeaders)
  const {data} = await api.get("/admin/translations?limit=100",adminHeaders)
  const ids = (data.translations ?? []).map(({id}) => id)
  if (ids.length) await api.post("/admin/translations/batch",{delete:ids},adminHeaders)
}

// The bodies seed through the product module. The bridge files the same records over Admin and
// hands back the rows, variant ids included, so product.variants[0].id resolves as it does upstream.
function container(server) {
  const {api,adminHeaders} = server
  const record = async (path,body) => {
    const {data} = await api.post(path,body,adminHeaders)
    return data.product ?? data.variant ?? data.order ?? data
  }
  return {resolve(module) {
    assert.equal(module,Modules.PRODUCT,"these bodies only seed products: "+module)
    return {async createProducts(bodies) {
      const made = []
      for (const {variants = [],...product} of bodies) {
        const row = await record("/admin/products",product)
        assert.ok(row.id,"the product create returned no id")
        if (variants.length && !(row.variants ?? []).length)
          row.variants = await Promise.all(variants.map(
            variant => record("/admin/products/"+row.id+"/variants",variant)))
        made.push(row.id)
        server.made.push(row.id)
      }
      return made
    }}
  }}
}

for (const server of directories()) describe(server.name+" Admin Translation Statistics API", () => {
  server.made = []
  before(async () => configure(server))
  beforeEach(async () => clear(server))
  after(async () => clear(server))
  cases({api:server.api,adminHeaders:server.adminHeaders,
    appContainer:container(server),Modules})
})
