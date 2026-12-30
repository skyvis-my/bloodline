import {describe,it} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import ranges from "./ranges.json" with {type:"json"}
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const [{api,adminHeaders}] = directories()
const storeHeaders = {headers:{Authorization:"Bearer alice"}}
const admin = async (path,body) => (await api.post("/admin/"+path,body,adminHeaders)).data
const {sales_channel:salesChannel} = await admin("sales-channels",{name:"Promotion limits "+randomUUID()})
const {region} = (await api.get("/store/regions/reg_us",storeHeaders)).data
const {product} = await admin("products",{
  title:"Promotion limit shirt",status:"published",sales_channels:[{id:salesChannel.id}],
  options:[{title:"Size",values:["S"]}],
  variants:[{title:"S",sku:randomUUID(),options:{Size:"S"},manage_inventory:false,
    prices:[{currency_code:"usd",amount:1500}]}],
})
const promotion = {}
async function prepare(index) {
  const [,line] = ranges[index]
  if (line <= 231) return
  const {promotion:created} = await admin("promotions",{
    code:"LIMIT_"+line,type:"standard",status:"active",limit:line===315 ? 3 : 10,
    application_method:{type:"fixed",target_type:"items",allocation:"across",value:100,currency_code:"usd"},
  })
  Object.assign(promotion,created)
}

describe("native Admin promotion limit management",()=>{
  cases({api,adminHeaders,storeHeaders,promotion,product,region,salesChannel,prepare})
})

it("includes selected shipping in the pending collection before checkout email", async t => {
  const {shipping_option} = await admin("shipping-options", {
    id:"pending-"+randomUUID(),name:"Standard",country:"us",currency:"usd",amount:1000,
  })
  t.after(async () => {
    await api.delete("/admin/shipping-options/"+shipping_option.id,adminHeaders)
  })
  const {data:{cart}} = await api.post("/store/carts",{
    region_id:region.id, sales_channel_id:salesChannel.id,
    shipping_address:{country_code:"US",address_1:"1 Main St"},
    items:[{variant_id:product.variants[0].id,quantity:1}],
  },storeHeaders)
  const {data:{cart:priced}} = await api.post("/store/carts/"+cart.id+"/shipping-methods",
    {option_id:shipping_option.id},storeHeaders)
  assert.equal(priced.quote,null)
  assert.equal(priced.shipping_total,1000)
  assert.equal(priced.total,cart.total+1000)
  const {data:{payment_collection}} = await api.post("/store/payment-collections",{cart_id:cart.id},storeHeaders)
  assert.equal(payment_collection.amount,priced.total)
})
