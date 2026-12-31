import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {afterEach,before,beforeEach,describe,it} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT,"native")
const [{api:client,adminHeaders,storeHeaders}] = directories()
const api = client.create({headers:storeHeaders.headers})
const stamp = "catalog-store-variant-" + randomUUID().slice(0,8)
const post = async (path,body) => (await client.post("/admin/"+path,body,adminHeaders)).data
const channel = async body => (await post("sales-channels",body)).sales_channel
const location = async body => (await post("stock-locations",body)).stock_location
const item = async body => (await post("inventory-items",body)).inventory_item
const level = ({inventory_item_id,...body}) =>
  post("inventory-items/"+inventory_item_id+"/location-levels",body)
const attach = (path,id) => post(path,{add:[id]})
const publishableKey = {}
const seeded = []
let booted

function assign(target,source){
  for(const key of Object.keys(target)) delete target[key]
  Object.assign(target,source)
}

// Upstream builds its store, region, shipping profile and publishable key in beforeAll and restores a
// database snapshot between cases. The native server keeps its rows, so the fixtures are created once
// here and the publishable key is replaced before every case: each pinned count then reads a scope the
// suite itself opened, exactly as it did on the restored snapshot, and nothing is widened for anyone.
async function boot(){
  if (booted) return booted
  const {data} = await client.get("/admin/stores",adminHeaders)
  const store = data.stores?.[0]
  assert.ok(store?.id,stamp+" found no store to scope the publishable key")
  const shippingProfile = (await post("shipping-profiles",{name:stamp,type:"default"})).shipping_profile
  assert.ok(shippingProfile?.id,stamp+" refused the upstream shipping profile body")
  const region = (await post("regions",{name:"Test Region",currency_code:"usd"})).region
  assert.ok(region?.id,stamp+" refused the upstream region body")
  booted = {store,region,shippingProfile,publishableKey}
  return booted
}

async function rebindKey(){
  const row = (await post("api-keys",{title:stamp,type:"publishable"})).api_key
  assert.ok(row?.id,stamp+" refused the upstream publishable key body")
  assign(publishableKey,{...row,token:row.id})
  storeHeaders.headers["x-publishable-api-key"] = publishableKey.token
}

// The module level fixture creates links separately, so the pinned inventory case is served by the
// Admin operations. A usd price and inventory management are added because the native store projection
// only reports a variant that is priced in the channel currency, and the implicit stock item created by
// the product workflow is removed so the case links the inventory item it names.
function getContainer(){
  const variants = new Map()
  const many = fn => rows => Promise.all(rows.map(fn))
  const services = {
    sales_channel:{createSalesChannels:many(channel)},
    stock_location:{createStockLocations:many(location)},
    inventory:{createInventoryItems:many(item),createInventoryLevels:many(level)},
    api_key:{createApiKeys:many(async ({title,type}) => {
      const row = (await post("api-keys",{title,type})).api_key
      assert.ok(row?.id,stamp+" refused the upstream api key body")
      return {...row,token:row.id}
    })},
    product:{async createProducts(body){
      const {shippingProfile} = await boot()
      const {product} = await post("products",{...body,
        shipping_profile_id:shippingProfile.id,
        sales_channels:[],
        variants:(body.variants ?? []).map(variant => ({
          manage_inventory:true,
          prices:[{currency_code:"usd",amount:100}],...variant}))})
      assert.ok(product?.id,stamp+" refused the upstream inventory product body")
      seeded.push(product.id)
      for(const variant of product.variants ?? []){
        const path = "products/"+product.id+"/variants/"+variant.id+"/inventory-items"
        variants.set(variant.id,path)
        for(const link of variant.inventory_items ?? []){
          await client.delete("/admin/"+path+"/"+link.inventory_item_id,adminHeaders)
        }
      }
      return product
    }},
    remoteLink:{async create(rows){
      for(const {product,sales_channel,stock_location,inventory,api_key,data} of rows){
        const id = sales_channel?.sales_channel_id
        if(inventory) await post(variants.get(product.variant_id),{required_quantity:1,...inventory,...data})
        else if(product) await attach("sales-channels/"+id+"/products",product.product_id)
        else if(stock_location) await attach("stock-locations/"+stock_location.stock_location_id+
          "/sales-channels",id)
        else await attach("api-keys/"+api_key.publishable_key_id+"/sales-channels",id)
      }
    }}
  }
  return {resolve:name => services[name]}
}

async function createVariantProduct(title,channelId){
  const {product} = await post("products",{title,status:"published",
    shipping_profile_id:(await boot()).shippingProfile.id,
    sales_channels:[{id:channelId}],
    options:[{title:"size",values:["large","small"]}],
    variants:[{title:"one",options:{size:"large"},sku:title+"-sku",manage_inventory:false,
      prices:[{currency_code:"usd",amount:100},{currency_code:"eur",amount:45}]}]})
  assert.ok(product?.id,stamp+" refused the upstream product body")
  seeded.push(product.id)
  return product
}

async function forgetSeed(){
  while(seeded.length) await client.delete("/admin/products/"+seeded.pop(),adminHeaders).catch(()=>{})
}

describe("native store product variants",()=>{
  before(async()=>{ await boot() })

  // Registered before cases() attaches its own hook, so the key is always freshly scoped when a
  // pinned body runs, and no row this suite created survives into the next case.
  beforeEach(async()=>{
    await forgetSeed()
    await rebindKey()
  })

  cases({api,adminHeaders,storeHeaders,getContainer,boot})

  // Native invariants for this slice: the variant list is stable between identical requests and never
  // carries a variant of an unpublished product or one outside the publishable key scope.
  describe("store variant visibility",()=>{
    it("lists only the channel variants the key opens, in a stable order",async()=>{
      const scope = await channel({name:stamp+" scope"})
      const own = await createVariantProduct("scope variant",scope.id)
      const hidden = await createVariantProduct("hidden variant",
        (await channel({name:stamp+" hidden"})).id)
      await attach("api-keys/"+publishableKey.id+"/sales-channels",scope.id)
      const read = async () => (await api.get("/store/product-variants",storeHeaders)).data
      const first = await read()
      assert.deepEqual(first.variants.map(variant => variant.id),own.variants.map(v => v.id),
        "the key leaked a variant outside its sales channel")
      assert.equal(first.count,own.variants.length,"variant count disagrees with the rows")
      assert.equal(JSON.stringify(await read()),JSON.stringify(first),
        "variant ordering is not stable between identical requests")
      const {data} = await api.get("/store/product-variants/"+hidden.variants[0].id,
        {...storeHeaders,validateStatus:status => status === 404})
      assert.equal(data.message,"Product variant with id: "+hidden.variants[0].id+" was not found")
    })

    it("hides a variant whose product is not published",async()=>{
      const scope = await channel({name:stamp+" draft scope"})
      const draft = await createVariantProduct("draft host",scope.id)
      await post("products/"+draft.id,{status:"draft"})
      await attach("api-keys/"+publishableKey.id+"/sales-channels",scope.id)
      const {data} = await api.get("/store/product-variants",storeHeaders)
      assert.deepEqual(data.variants.map(variant => variant.id),[],"a draft variant is store visible")
      const {data:listed} = await api.get("/store/products",storeHeaders)
      assert.ok(!(listed.products ?? []).some(row => row.id === draft.id),
        "a draft product is store visible")
    })

    it("refuses a channel outside the publishable key scope",async()=>{
      const other = await channel({name:stamp+" foreign"})
      const {data} = await api.get("/store/product-variants?sales_channel_id[]="+other.id,
        {...storeHeaders,validateStatus:status => status === 400})
      assert.equal(data.message,"Requested sales channel is not part of the publishable key")
    })
  })

  afterEach(async()=>{ await forgetSeed() })
})
