import { collectionWrites } from "../catalog/collection-writes.mjs"
import { randomUUID } from "node:crypto"
import { before, describe, it } from "node:test"
import { readFileSync } from "node:fs"
import assert from "node:assert/strict"
import axios from "axios"
import { cases } from "../cases.mjs"

const fixture = JSON.parse(readFileSync(process.env.FIXTURE))
const inputs = JSON.parse(readFileSync(new URL("../fixtures.json", import.meta.url)))
const api = axios.create({baseURL: process.env.MARKET_BASE, timeout: 5000})
const admin = {headers: {Authorization: "Bearer admin"}}
const tags = [], types = []
for (const value of inputs.values) {
  tags.push((await api.post("/admin/product-tags", value, admin)).data.product_tag)
  const {data} = await api.post("/admin/product-types", value, admin)
  types.push(data.product_type)
}
const collections = []
for (const input of inputs.collections) {
  const response = await api.post("/admin/collections", input, admin)
  collections.push(response.data.collection)
}
const categories = {}
for (const [key, {parent, ...input}] of Object.entries(inputs.categories)) {
  if (parent) input.parent_category_id = categories[parent].id
  const response = await api.post("/admin/product-categories", input, admin)
  categories[key] = response.data.category
}
function register(name, client, headers, rows, tree, adminHeaders, type1, customerHeaders = headers) {
  assert.equal(new Set(rows.map(row => row.id)).size, 3)
  const [baseCollection,baseCollection1,baseCollection2] = rows
  describe(name, () => cases({api: client, adminHeaders, type1, storeHeaders: {headers}, storeHeadersWithCustomer: {headers:customerHeaders},
    baseCollection,baseCollection1,baseCollection2,...tree}))
}
const medusa = axios.create({baseURL:"http://127.0.0.1:18529", timeout:5000})
const headers = {"x-publishable-api-key":fixture.key}
const credentials = {email:"cart@example.test",password:randomUUID()}
const auth = "/auth/customer/emailpass"
const registration = await medusa.post(auth+"/register", credentials)
await medusa.post("/store/customers", {email:credentials.email},
  {headers:{...headers,authorization:"Bearer "+registration.data.token}})
const login = await medusa.post(auth, credentials)
register("Medusa", medusa, headers, fixture.collections, fixture.categories,
  {auth:{username:fixture.admin,password:""}}, fixture.type1,
  {...headers,authorization:"Bearer "+login.data.token})
register("Market", api, {Authorization:"Bearer alice"}, collections, categories, admin, types[0])

describe("Market filter boundaries", () => {
  it("keeps the matched count beyond the last page", async () => {
    const {data} = await api.get("/store/collections?offset=3&limit=1", admin)
    assert.deepEqual(data,{collections:[],limit:1,offset:3,count:3})
  })
  it("isolates the same external ID lookup by tenant", async () => {
    const {data} = await api.get("/store/product-tags?external_id=ext-test-01",
      {headers:{Authorization:"Bearer other"}})
    assert.equal(data.count,0)
    assert.deepEqual(data.product_tags,[])
  })
  it("rejects duplicate filters", async () => {
    await assert.rejects(api.get("/store/product-types?q=1&q=2",admin),
      error => error.response?.status === 400)
  })
})

describe("Market category access", () => {
  it("preserves internal records in Admin and omits them from Store counts", async () => {
    const {data} = await api.get("/admin/product-categories/"+categories.internalParent.id,admin)
    assert.equal(data.category.is_internal,true)
    const list = await api.get("/store/product-categories",admin)
    assert.equal(list.data.count,5)
    assert.deepEqual(list.data.categories,list.data.product_categories)
    const child = list.data.categories.find(row => row.id === categories.childOfInternal.id)
    assert.equal(child.parent_id,null)
    assert.equal(child.parent_category_id,null)
  })
})

describe("Market Admin filters", () => {
  it("checks the Admin role before accepting a filtered request", async () => {
    await assert.rejects(api.get("/admin/product-tags?q=1",
      {headers:{Authorization:"Bearer alice"}}), error => error.response?.status === 403)
  })
  it("does not allow duplicate external IDs under different spellings", async () => {
    await assert.rejects(api.get("/admin/product-tags?external_id=a&external_id[]=b",admin),
      error => error.response?.status === 400)
  })
})

function registerWrites(name, client, adminHeaders, products) {
  let serial = 0
  describe(name+" collection writes", () => collectionWrites({
    api: client, adminHeaders,
    async prepare() {
      const {data} = await client.post("/admin/collections", {
        title: "fixture-"+(++serial), external_id: "ext-collection-01"
      },adminHeaders)
      assert.ok(data.collection.id)
      return {collection:data.collection, products}
    }
  }))
}
const localProducts = []
for (const [id,title] of [["coll-a","test-product"],["coll-b","test-product1"]]) {
  await api.post("/admin/products",{id,title,unit_price:100,stock:1},admin)
  localProducts.push({id,title})
}
registerWrites("Medusa",medusa,{auth:{username:fixture.admin,password:""}},fixture.products)
registerWrites("Market",api,admin,localProducts)

describe("Market collection integrity", () => {
  const path = "/admin/collections"
  it("keeps a default handle stable across renames and rejects a conflicting update", async () => {
    const created = (await api.post(path,{title:"Winter Sale"},admin)).data.collection
    assert.equal(created.handle,"winter-sale")
    const target = path+"/"+created.id
    const renamed = (await api.post(target,{title:"Autumn"},admin)).data.collection
    assert.equal(renamed.handle,created.handle)
    await assert.rejects(api.post(target,{title:"Changed",handle:"test-collection1"},admin),
      error => error.response?.status === 409)
    assert.deepEqual((await api.get(target,admin)).data.collection,renamed)
  })
  it("rejects unsupported expansions before changing membership", async () => {
    const target = path+"/"+collections[1].id
    await assert.rejects(api.post(target+"/products?fields=*unknown",{add:["coll-a"]},admin),
      error => error.response?.status === 400)
    assert.deepEqual((await api.get(target+"?fields=*products",admin)).data.collection.products,[])
  })
  it("scopes the collection and product join to the same tenant", async () => {
    const target = path+"/"+collections[2].id
    const linked = await api.post(target+"/products?fields=*products",{add:["tea"]},admin)
    assert.deepEqual(linked.data.collection.products.map(p => p.title),["Tea"])
    const foreign = {headers:{Authorization:"Bearer second-admin"}}
    assert.deepEqual((await api.get(target+"?fields=*products",foreign)).data,{})
    await assert.rejects(api.post(target,{title:"Changed"},foreign),
      error => error.response?.status === 404)
  })
})

import {visibility} from "../visibility/visibility.mjs"
visibility("Medusa",medusa.create(),{auth:{username:fixture.admin,password:""}},{headers},fixture)
visibility("Market",api.create(),admin,{headers:{Authorization:"Bearer alice"}}, {tags,types,collections,retail:"retail",wholesale:"wholesale"})

import {cases as regionCases} from "../regions/region.mjs"
for (const [name,client,adminHeaders,storeHeaders] of [
  ["Medusa",medusa,{auth:{username:fixture.admin,password:""}},{headers}],
  ["Market",api,admin,{headers:{Authorization:"Bearer alice"}}]
]) {
  const {data:{region}} = await client.post("/admin/regions",
    {name:"United Kingdom",currency_code:"gbp"},adminHeaders)
  describe(name+" region",()=>{
    regionCases({api:client,storeHeaders,adminHeaders,region})
    if (name === "Market") it("isolates provider links and rejects invalid replacement",async()=>{
      const path = "/store/regions/"+region.id+"?fields=*payment_providers"
      const update = "/admin/regions/"+region.id
      await assert.rejects(client.get(path,{headers:{Authorization:"Bearer other"}}),
        error=>error.response?.status===404)
      await assert.rejects(client.post(update,{payment_providers:["unknown"]},adminHeaders),
        error=>error.response?.status===400)
      const list = await client.get("/store/regions?fields=*payment_providers",storeHeaders)
      assert.deepEqual(list.data.regions.find(r=>r.id===region.id).payment_providers,
        [{id:"pp_system_default"}])
      await client.post(update,{payment_providers:[]},adminHeaders)
      assert.deepEqual((await client.get(path,storeHeaders)).data.region.payment_providers,[])
    })
  })
}

import {cases as cartFields} from "../cart/cart-fields.mjs"
for (const [name,client,adminHeaders,storeHeaders] of [
  ["Medusa",medusa,{auth:{username:fixture.admin,password:""}},{headers}],
  ["Market",api,admin,{headers:{Authorization:"Bearer alice"}}]
]) {
  const region = name === "Medusa" ? fixture.region :
    (await client.post("/admin/regions",{name:"US",currency_code:"usd"},adminHeaders)).data.region.id
  const {data:{cart}} = await client.post("/store/carts",
    {region_id:region,email:"tony@stark.com"},storeHeaders)
  describe(name+" cart fields",()=>{
    cartFields({api:client,cart,storeHeaders})
    if (name === "Market") it("keeps the selected region private to the cart owner",async()=>{
      const path = "/store/carts/"+cart.id
      const response = await client.get(path,storeHeaders)
      assert.equal(response.data.cart.region.id,region)
      assert.equal(response.data.cart.region.created_at,undefined)
      assert.equal(response.data.cart.email,"tony@stark.com")
      await assert.rejects(client.get(path+"?fields=%2Bregion.created_at",
        {headers:{Authorization:"Bearer bob"}}),error=>error.response?.status===404)
      await assert.rejects(client.post("/store/carts",{region_id:region},
        {headers:{Authorization:"Bearer other"}}),error=>error.response?.status===404)
    })
  })
}

import {fixtures as lineFixtures,cases as ownership} from "../cart/line-ownership.mjs"
for (const [name,client,adminHeaders,storeHeaders] of [
  ["Medusa",medusa,{auth:{username:fixture.admin,password:""}},{headers}],
  ["Market",api,admin,{headers:{Authorization:"Bearer alice"}}]
]) {
  const region = name === "Medusa" ? {id:fixture.region} :
    (await client.post("/admin/regions",{name:"United States",currency_code:"usd"},adminHeaders)).data.region
  const salesChannel = {id:name === "Medusa" ? fixture.retail : "retail"}
  const products = await lineFixtures(client,adminHeaders,salesChannel)
  describe(name+" line ownership",()=>{
    ownership({api:client,storeHeaders,region,salesChannel,...products})
    if (name !== "Market") return
    const input = {region_id:region.id,sales_channel_id:salesChannel.id,email:"buyer@example.test",
      items:[{variant_id:products.qualifier.variants[0].id,quantity:1},
        {variant_id:products.gift.variants[0].id,quantity:2}]}
    const create = async () => (await client.post("/store/carts",input,storeHeaders)).data.cart
    it("keeps two carts for the same shopper and SKU independent",async()=>{
      const a = await create(), b = await create()
      const line = cart=>cart.items.find(i=>i.product_id===products.qualifier.id)
      assert.notEqual(line(a).id,line(b).id)
      const path = "/store/carts/"+b.id
      await assert.rejects(client.delete(path+"/line-items/"+line(a).id,storeHeaders),
        error=>error.response?.status===404)
      assert.deepEqual((await client.get(path,storeHeaders)).data.cart,b)
    })
    it("allocates a single gift across personalized lines",async()=>{
      const gift = {variant_id:products.gift.variants[0].id,quantity:1}
      const {data:{cart}} = await client.post("/store/carts",{...input,
        items:[input.items[0],gift,{...gift,metadata:{engraving:"A"}}]},storeHeaders)
      assert.equal(cart.items.length,3)
      assert.equal(cart.discount_total,100)
      assert.equal(cart.total,200)
      const free = cart.items.filter(i=>i.discount_total===100)
      assert.equal(free.length,1)
      const {data:{parent}} = await client.delete("/store/carts/"+cart.id+"/line-items/"+free[0].id,storeHeaders)
      assert.equal(parent.discount_total,100)
      assert.equal(parent.total,100)
    })
    it("limits the free units and invalidates a quote after removing the qualifier",async()=>{
      const cart = await create()
      assert.equal(cart.total,200)
      assert.equal(cart.discount_total,100)
      const path = "/store/carts/"+cart.id
      const quote = async () => (await client.post(path+"/quote",
        {country:"us",email:input.email,address:"1 Main St",coupon:""},storeHeaders)).data.cart.quote
      assert.equal((await quote()).discount,10000)
      const qualifier = cart.items.find(i=>i.product_id===products.qualifier.id)
      const {data} = await client.delete(path+"/line-items/"+qualifier.id,storeHeaders)
      assert.equal(data.parent.quote,null)
      assert.equal(data.parent.discount_total,0)
      assert.equal((await quote()).discount,0)
    })
    it("adds variants incrementally and checks channel membership again after unlink",async()=>{
      const {data:{cart}} = await client.post("/store/carts",{...input,items:[]},storeHeaders)
      const path = "/store/carts/"+cart.id
      const add = async item => (await client.post(path+"/line-items",item,storeHeaders)).data.cart
      const first = await add(input.items[0])
      const second = await add(input.items[0])
      assert.equal(second.items[0].id,first.items[0].id)
      assert.equal(second.items[0].quantity,2)
      assert.equal(second.items[0].unit_price,100)
      await assert.rejects(add({...input.items[0],quantity:99}),e=>e.response?.status===409)
      const listing = "/admin/sales-channels/"+salesChannel.id+"/products"
      const {data:{channellinks}} = await client.get(listing,adminHeaders)
      await client.post(listing,{products:channellinks.products.filter(id=>id!==products.qualifier.id)},adminHeaders)
      try {
        await assert.rejects(add(input.items[0]),e=>e.response?.status===404)
        const line = path+"/line-items/"+first.items[0].id
        await assert.rejects(client.post(line,{quantity:3},storeHeaders),e=>e.response?.status===404)
        await assert.rejects(client.post(path+"/quote",
          {country:"us",email:input.email,address:"1 Main St",coupon:""},storeHeaders),e=>e.response?.status===400)
        assert.deepEqual((await client.delete(line,storeHeaders)).data.parent.items,[])
      } finally {
        await client.post(listing,{products:channellinks.products},adminHeaders)
      }
    })
    it("refuses an unconfigured channel before inserting cart lines",async()=>{
      await assert.rejects(client.post("/store/carts",{...input,sales_channel_id:"wholesale"},storeHeaders),
        error=>error.response?.status===404)
    })
  })
}

import {cases as metadataCases} from "../cart/cart-metadata.mjs"
import {variantChecks} from "../catalog/variants.mjs"
for (const [name,client,adminHeaders,storeHeaders] of [
  ["Medusa",medusa,{auth:{username:fixture.admin,password:""}},{headers}],
  ["Market",api,admin,{headers:{Authorization:"Bearer alice"}}]
]) {
  const region_id = name === "Medusa" ? fixture.region :
    (await client.post("/admin/regions",{name:"US",currency_code:"usd"},adminHeaders)).data.region.id
  const sales_channel_id = name==="Medusa" ? fixture.retail : "retail"
  const input = {region_id,sales_channel_id,email:"variant@example.test"}
  const productBody = {
    title:"Engraved cup",status:"published",sales_channels:[{id:sales_channel_id}],
    options:[{title:"size",values:["small","large"]}],
    variants:["small","large"].map((size,i)=>({
      title:size,options:{size},manage_inventory:name==="Market",
      sku:"engraved-"+size,prices:[{amount:i===0?10:15,currency_code:"usd"}]
    }))
  }
  const publish = async body=>(await client.post("/admin/products",body,adminHeaders)).data.product
  if (name==="Market") {
    const bad = structuredClone(productBody)
    bad.variants[1].options.size="undeclared"
    await assert.rejects(publish(bad),e=>e.response?.status===400)
  }
  const product = await publish(productBody)
  const {data:{cart}} = await client.post("/store/carts",{...input,
    items:[{variant_id:product.variants[0].id,quantity:1}]},storeHeaders)
  describe(name+" personalized variants",()=>{
    metadataCases({api:client,cart,product,storeHeaders})
    variantChecks({name,api:client,input,product,storeHeaders,adminHeaders})
  })
}

import {inventory} from "../locations/inventory.mjs"
await inventory("Medusa",medusa,{auth:{username:fixture.admin,password:""}},{headers},fixture,
  {headers:{...headers,authorization:"Bearer "+login.data.token}})
await inventory("Market",api,admin,{headers:{Authorization:"Bearer alice"}},fixture)

import {discovery} from "../catalog/variant-fixture.mjs"
await discovery("Medusa",medusa,{auth:{username:fixture.admin,password:""}},fixture)
await discovery("Market",api,admin,fixture)

import {cases as localeCases} from "./store-locales.mjs"
for (const [name,client,adminHeaders,storeHeaders] of [
  ["Medusa",medusa,{auth:{username:fixture.admin,password:""}},{headers}],
  ["Market",api,admin,{headers:{Authorization:"Bearer alice"}}]
]) {
  describe(name+" Store locales",()=>{
    const codes=["en-US","fr-FR","de-DE"]
    const registry={
      listStores:async()=> (await client.get("/admin/stores",adminHeaders)).data.stores,
      updateStores:async(id,patch)=> (await client.post("/admin/stores/"+id,patch,adminHeaders)).data.store
    }
    const appContainer={resolve:service=>{assert.equal(service,"store");return registry}}
    before(async()=>{
      if(name==="Market") {
        await client.post("/admin/stores",{id:"primary",name:"Primary",country:"us",currency:"usd",active:true},adminHeaders)
        const labels={"en-US":"English (United States)","de-DE":"German (Germany)","fr-FR":"French (France)","es-ES":"Spanish (Spain)"}
        for (const locale of [...codes,"es-ES"]) {
          await client.post("/admin/locales",{locale,name:labels[locale]},adminHeaders)
        }
      }
      const [store]=await registry.listStores()
      await registry.updateStores(store.id,{supported_locales:codes.map(locale_code=>({locale_code}))})
    })
    localeCases({api:client,storeHeaders,appContainer})
    if(name==="Market") it("rolls back an unknown locale and keeps the configured display name",async()=>{
      const [store]=await registry.listStores()
      const update=tags=>registry.updateStores(store.id,{supported_locales:tags.map(locale_code=>({locale_code}))})
      await update(["es-ES"])
      await assert.rejects(update(["en-US","it-IT"]),e=>e.response?.status===400)
      await assert.rejects(update(["en-US","en-US"]),e=>e.response?.status===400)
      const {data}=await client.get("/store/locales",storeHeaders)
      assert.deepEqual(data.locales,[{code:"es-ES",name:"Spanish (Spain)"}])
    })
  })
}

import {groups} from "../customers/group-fixture.mjs"
groups("Medusa",medusa,{auth:{username:fixture.admin,password:""}})
groups("Market",api,admin)
import {pricingTests} from "../pricing/tier-fixture.mjs"
await pricingTests("Medusa",medusa,{auth:{username:fixture.admin,password:""}},{headers},fixture,{headers:{...headers,authorization:"Bearer "+login.data.token}})
await pricingTests("Market",api,admin,{headers:{Authorization:"Bearer alice"}},fixture)
