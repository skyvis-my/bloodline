import assert from "node:assert/strict"
import {before,describe,it} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT,"native")
const [{api:client,adminHeaders,storeHeaders}] = directories()
const api = client.create({headers:storeHeaders.headers})
const post = async (path,body) => (await client.post("/admin/"+path,body,adminHeaders)).data
const channel = async body => (await post("sales-channels",body)).sales_channel
const location = async body => (await post("stock-locations",body)).stock_location
const item = async body => (await post("inventory-items",body)).inventory_item
const level = ({inventory_item_id,...body}) => post("inventory-items/"+inventory_item_id+"/location-levels",body)
const key = async ({title,type}) => {
  const row = (await post("api-keys",{title,type})).api_key
  return {...row,token:row.id}
}
const attach = (path,id) => post(path,{add:[id]})
const fixture = Object.fromEntries(["product","product2","variant","inventoryItem1","inventoryItem2",
  "location1","location2","salesChannel1","salesChannel2","publishableKey1"].map(name=>[name,{}]))
let profile
const create = async body => (await post("products",{shipping_profile_id:profile.id,status:"published",...body})).product

// The module-level fixture creates links separately. Use the native Admin operations
// and remove the implicit stock item created by the HTTP product workflow.
function getContainer() {
  const variants = new Map()
  const many = fn => rows => Promise.all(rows.map(fn))
  const services = {
    sales_channel:{createSalesChannels:many(channel)},
    stock_location:{createStockLocations:many(location)},
    inventory:{createInventoryItems:many(item),createInventoryLevels:many(level)},
    api_key:{createApiKeys:many(key)},
    product:{async createProducts(body) {
      const product = await create({...body,sales_channels:[]})
      for (const variant of product.variants) {
        const path = "products/"+product.id+"/variants/"+variant.id+"/inventory-items"
        variants.set(variant.id,path)
        for (const link of variant.inventory_items) {
          await client.delete("/admin/"+path+"/"+link.inventory_item_id,adminHeaders)
        }
      }
      return product
    }},
    remoteLink:{async create(rows) {
      for (const {product,sales_channel,stock_location,inventory,api_key,data} of rows) {
        const id = sales_channel?.sales_channel_id
        if (inventory) await post(variants.get(product.variant_id),{required_quantity:1,...inventory,...data})
        else if (product) await attach("sales-channels/"+id+"/products",product.product_id)
        else if (stock_location) await attach("stock-locations/"+stock_location.stock_location_id+"/sales-channels",id)
        else await attach("api-keys/"+api_key.publishable_key_id+"/sales-channels",id)
      }
    }}
  }
  return {resolve:name=>services[name]}
}

describe("Store product inventory by sales channel",()=>{
  before(async()=>{
    profile = (await post("shipping-profiles",{name:"Inventory",type:"default"})).shipping_profile
    for (const n of [1,2]) {
      Object.assign(fixture["salesChannel"+n],await channel({name:"Sales "+n}))
      Object.assign(fixture["inventoryItem"+n],await item({sku:"test-sku-"+n}))
      Object.assign(fixture["location"+n],await location({name:"Warehouse "+n}))
      await level({location_id:fixture["location"+n].id,inventory_item_id:fixture["inventoryItem"+n].id,
        stocked_quantity:n===1?20:30})
      await attach("stock-locations/"+fixture["location"+n].id+"/sales-channels",fixture.salesChannel1.id)
    }
    const sales_channels = [fixture.salesChannel1,fixture.salesChannel2].map(({id})=>({id}))
    Object.assign(fixture.product,await create({title:"Kit",sales_channels,variants:[{
      title:"Managed",manage_inventory:true,prices:[{currency_code:"usd",amount:3000}],
      inventory_items:[fixture.inventoryItem1,fixture.inventoryItem2].map(({id})=>({
        inventory_item_id:id,required_quantity:20}))
    }]}))
    Object.assign(fixture.variant,fixture.product.variants[0])
    Object.assign(fixture.product2,await create({title:"Unmanaged",sales_channels,
      variants:[{title:"Unmanaged",manage_inventory:false,prices:[]}]}))
    Object.assign(fixture.publishableKey1,await key({title:"Stock",type:"publishable"}))
    await attach("api-keys/"+fixture.publishableKey1.id+"/sales-channels",fixture.salesChannel1.id)
  })
  cases({api,adminHeaders,getContainer,...fixture})
  it("combines regional price and channel quantity without exposing warehouse records",async()=>{
    const single = await key({title:"Combined",type:"publishable"})
    await attach("api-keys/"+single.id+"/sales-channels",fixture.salesChannel1.id)
    const headers = {"x-publishable-api-key":single.token}
    const path = "/store/products/"+fixture.product.id
    const fields = "variants.inventory_quantity,variants.calculated_price"
    const {data} = await api.get(path+"?region_id=reg_us&fields="+fields,{headers})
    const [row] = data.product.variants
    assert.equal(row.inventory_quantity,1)
    assert.equal(row.calculated_price.calculated_amount,3000)
    assert.equal(row.inventory_items,undefined)
    await api.get(path+"?fields=variants.inventory_items.inventory.location_levels.*",
      {validateStatus:status=>status===400})
  })
})
