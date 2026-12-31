import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {before,beforeEach,describe,it} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT,"native")
const [{api:client,adminHeaders,storeHeaders}] = directories()
const api = client.create({headers:storeHeaders.headers})
const stamp = "catalog-store-collection-" + randomUUID().slice(0,8)
const post = async (path,body) => (await client.post("/admin/"+path,body,adminHeaders)).data
const names = ["baseCollection","baseCollection1","baseCollection2","retailChannel","wholesaleChannel",
  "publishableKey"]
const fixture = Object.fromEntries(names.map(name => [name,{}]))
const profile = {}

function assign(target,source){
  for(const key of Object.keys(target)) delete target[key]
  Object.assign(target,source)
}

// Upstream restores a database snapshot between cases. The native server keeps its rows, so every
// case starts from the three collections created below and no product this suite wrote. Demo products
// stay: other suites pin them, and deleting them here would only move the failure somewhere else. The
// pinned whole-table counts and the newest-first page depend on that clearing, which is asserted.
let seeded = null
async function clear(path,key){
  const list = async () => {
    const {data} = await client.get("/admin/"+path+"?limit=100"+
      (key === "products" ? "&fields=id" : ""),adminHeaders)
    return data[key] ?? []
  }
  if(key === "products" && !seeded) seeded = (await list()).map(row => row.id)
  const mine = async () => key !== "products" ? list()
    : (await list()).filter(row => !seeded.includes(row.id))
  for(const row of await mine()){
    await client.delete("/admin/"+path+"/"+row.id,adminHeaders).catch(()=>{})
  }
  assert.deepEqual((await mine()).map(row => row.id),[],"native kept "+key+" rows that refuse deletion")
}

async function createProduct(title,status,group,channelId){
  const {product} = await post("products",{
    title,status,
    shipping_profile_id:profile.id,
    sales_channels:[{id:channelId ?? fixture.retailChannel.id}],
    collection_id:group.id,
    options:[{title:"size",values:["one"]}],
    variants:[{title:"one",options:{size:"one"},sku:title+"-sku",
      prices:[{currency_code:"usd",amount:10}]}]
  })
  assert.ok(product?.id,stamp+" refused the upstream product body")
  return product
}

describe("native store collections",()=>{
  before(async()=>{
    assign(profile,(await post("shipping-profiles",{name:stamp,type:"default"})).shipping_profile)
    assert.ok(profile?.id,stamp+" refused the upstream shipping profile body")
    await clear("products","products")
    await clear("collections","collections")
    assign(fixture.retailChannel,(await post("sales-channels",{name:stamp+" retail"})).sales_channel)
    assign(fixture.wholesaleChannel,(await post("sales-channels",
      {name:stamp+" wholesale"})).sales_channel)
    const key = (await post("api-keys",{title:stamp,type:"publishable"})).api_key
    assign(fixture.publishableKey,{...key,token:key.id})
    await post("api-keys/"+key.id+"/sales-channels",{add:[fixture.retailChannel.id]})
    storeHeaders.headers["x-publishable-api-key"] = fixture.publishableKey.token
    // Declaration order fixes the pinned newest-first page in "lists collections".
    assign(fixture.baseCollection,(await post("collections",
      {title:"test-collection",external_id:"ext-collection-01"})).collection)
    assign(fixture.baseCollection1,(await post("collections",
      {title:"test-collection1"})).collection)
    assign(fixture.baseCollection2,(await post("collections",
      {title:"test-collection2"})).collection)
    for(const group of [fixture.baseCollection,fixture.baseCollection1,fixture.baseCollection2]){
      assert.ok(group?.id,stamp+" refused the upstream collection body")
    }
  })

  beforeEach(async()=>{
    await clear("products","products")
    const {data} = await client.get("/admin/collections?limit=100&fields=id,*products",adminHeaders)
    for(const group of data.collections ?? []){
      assert.deepEqual(group.products ?? [],[],"native kept a collection link after product deletion")
    }
  })

  cases({api,adminHeaders,storeHeaders,baseCollection:fixture.baseCollection,
    baseCollection1:fixture.baseCollection1,baseCollection2:fixture.baseCollection2,
    retailChannel:fixture.retailChannel,wholesaleChannel:fixture.wholesaleChannel})

  // Native invariants for this slice: paging must neither repeat nor drop a collection and no
  // store projection may carry a hidden product.
  describe("store link visibility",()=>{
    beforeEach(async()=>{
      await createProduct("draft product","draft",fixture.baseCollection)
      await createProduct("published product","published",fixture.baseCollection)
      await createProduct("wholesale product","published",fixture.baseCollection,
        fixture.wholesaleChannel.id)
    })

    it("returns every collection exactly once across stable pages",async()=>{
      const page = async offset => (await api.get("/store/collections?limit=1&offset="+offset,
        storeHeaders)).data
      const seen = []
      for(const offset of [0,1,2]){
        const body = await page(offset)
        assert.equal(body.collections.length,1,"page "+offset+" is empty")
        assert.deepEqual([body.count,body.limit,body.offset],[3,1,offset],"page "+offset+" metadata")
        seen.push(body.collections[0].id)
      }
      assert.deepEqual(new Set(seen).size,3,"pages repeated a collection: "+seen.join(","))
      const again = []
      for(const offset of [0,1,2]) again.push((await page(offset)).collections[0].id)
      assert.deepEqual(again,seen,"collection ordering is not stable between identical requests")
    })

    it("never projects a hidden product through a collection endpoint",async()=>{
      const paths = ["/store/collections","/store/collections/"+fixture.baseCollection.id,
        "/store/collections/"+fixture.baseCollection1.id]
      for(const path of paths){
        for(const fields of ["","?fields=id","?fields=id,products.title","?fields=*products",
          "?fields=id,title,products.id,products.title,products.variants.sku"]){
          const {data} = await api.get(path+fields,storeHeaders)
          const body = JSON.stringify(data)
          assert.ok(!body.includes("draft product"),"leaked a draft product: "+path+fields)
          assert.ok(!body.includes("wholesale product"),"leaked an out-of-channel product: "+path+fields)
          assert.ok(!body.includes("published product-sku"),
            "leaked a variant sku without a sku field: "+path+fields)
        }
      }
      const {data} = await api.get("/store/collections?fields=id,title,products.title,"+
        "products.variants.sku",storeHeaders)
      const group = data.collections.find(row => row.id === fixture.baseCollection.id)
      assert.deepEqual((group.products ?? []).map(product => product.title),["published product"])
      assert.deepEqual(JSON.stringify(data).match(/"sku":"[^"]*"/g),['"sku":"published product-sku"'],
        "variant sku projection is not limited to visible products")
    })

    it("keeps a second tenant catalog group out of the public projection",async()=>{
      const {data} = await api.get("/store/collections?limit=100",storeHeaders)
      const body = JSON.stringify(data)
      for(const foreign of ["pcol_second_pantry","second-pantry","Second Pantry"]){
        assert.ok(!body.includes(foreign),"leaked "+foreign+" into /store/collections")
      }
    })
  })
})
