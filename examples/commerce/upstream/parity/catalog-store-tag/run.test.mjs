import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {before,beforeEach,describe,it} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT,"native")
const [{api:client,adminHeaders,storeHeaders}] = directories()
const api = client.create({headers:storeHeaders.headers})
const stamp = "catalog-store-tag-" + randomUUID().slice(0,8)
const post = async (path,body) => (await client.post("/admin/"+path,body,adminHeaders)).data
const names = ["tag1","tag2","retailChannel","wholesaleChannel","publishableKey"]
const fixture = Object.fromEntries(names.map(name => [name,{}]))
const profile = {}

function assign(target,source){
  for(const key of Object.keys(target)) delete target[key]
  Object.assign(target,source)
}

// Upstream restores a database snapshot between cases. The native server keeps its rows, so every
// case starts from the two tags created once below and no product this suite wrote; the pinned counts
// and the free text search only hold under that. Demo products stay: other suites pin them, and the
// clearing itself is asserted.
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
    tags:[{id:group.id}],
    sales_channels:[{id:channelId ?? fixture.retailChannel.id}],
    options:[{title:"size",values:["one"]}],
    variants:[{title:"one",options:{size:"one"},sku:title+"-sku",
      prices:[{currency_code:"usd",amount:10}]}]
  })
  assert.ok(product?.id,stamp+" refused the upstream product body")
  return product
}

describe("native store product tags",()=>{
  before(async()=>{
    assign(profile,(await post("shipping-profiles",{name:stamp,type:"default"})).shipping_profile)
    assert.ok(profile?.id,stamp+" refused the upstream shipping profile body")
    await clear("products","products")
    await clear("product-tags","product_tags")
    assign(fixture.retailChannel,(await post("sales-channels",{name:stamp+" retail"})).sales_channel)
    assign(fixture.wholesaleChannel,(await post("sales-channels",
      {name:stamp+" wholesale"})).sales_channel)
    const key = (await post("api-keys",{title:stamp,type:"publishable"})).api_key
    assign(fixture.publishableKey,{...key,token:key.id})
    await post("api-keys/"+key.id+"/sales-channels",{add:[fixture.retailChannel.id]})
    storeHeaders.headers["x-publishable-api-key"] = fixture.publishableKey.token
    assign(fixture.tag1,(await post("product-tags",{value:"test1",external_id:"ext-test-01"})).product_tag)
    assign(fixture.tag2,(await post("product-tags",{value:"test2"})).product_tag)
    for(const group of [fixture.tag1,fixture.tag2]){
      assert.ok(group?.id,stamp+" refused the upstream product tag body")
    }
  })

  beforeEach(async()=>{
    await clear("products","products")
    const {data} = await client.get("/admin/product-tags?limit=100&fields=id,*products",adminHeaders)
    for(const group of data.product_tags ?? []){
      assert.deepEqual(group.products ?? [],[],"native kept a tag link after product deletion")
    }
  })

  cases({api,adminHeaders,storeHeaders,tag1:fixture.tag1,tag2:fixture.tag2,
    retailChannel:fixture.retailChannel,wholesaleChannel:fixture.wholesaleChannel})

  // Native invariants for this slice: paging must neither repeat nor drop a tag and no store
  // projection may carry an unpublished or out-of-channel product.
  describe("store tag visibility",()=>{
    beforeEach(async()=>{
      await createProduct("draft product","draft",fixture.tag1)
      await createProduct("published product","published",fixture.tag1)
      await createProduct("wholesale product","published",fixture.tag1,fixture.wholesaleChannel.id)
      await createProduct("second tag product","published",fixture.tag2)
    })

    it("returns every tag exactly once across stable pages",async()=>{
      const page = async offset => (await api.get("/store/product-tags?limit=1&offset="+offset,
        storeHeaders)).data
      const seen = []
      for(const offset of [0,1]){
        const body = await page(offset)
        assert.equal(body.product_tags.length,1,"page "+offset+" is empty")
        assert.deepEqual([body.count,body.limit,body.offset],[2,1,offset],"page "+offset+" metadata")
        seen.push(body.product_tags[0].id)
      }
      assert.equal(new Set(seen).size,2,"pages repeated a tag: "+seen.join(","))
      const again = []
      for(const offset of [0,1]) again.push((await page(offset)).product_tags[0].id)
      assert.deepEqual(again,seen,"tag ordering is not stable between identical requests")
    })

    it("never projects a hidden product through a tag endpoint",async()=>{
      const paths = ["/store/product-tags","/store/product-tags/"+fixture.tag1.id,
        "/store/product-tags/"+fixture.tag2.id]
      for(const path of paths){
        for(const fields of ["","?fields=id","?fields=id,value,products.title","?fields=*products",
          "?fields=id,value,products.id,products.title,products.variants.sku"]){
          const {data} = await api.get(path+fields,storeHeaders)
          const body = JSON.stringify(data)
          assert.ok(!body.includes("draft product"),"leaked a draft product: "+path+fields)
          assert.ok(!body.includes("wholesale product"),"leaked an out-of-channel product: "+path+fields)
          assert.ok(!body.includes("published product-sku"),
            "leaked a variant sku without a sku field: "+path+fields)
        }
      }
    })

    it("keeps a second tenant tag out of the public projection",async()=>{
      const {data} = await api.get("/store/product-tags?limit=100",storeHeaders)
      const body = JSON.stringify(data)
      for(const foreign of ["ptag_second_tea","second tea","Second Tea"]){
        assert.ok(!body.includes(foreign),"leaked "+foreign+" into /store/product-tags")
      }
    })
  })
})
