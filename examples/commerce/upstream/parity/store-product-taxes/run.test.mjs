import assert from "node:assert/strict"
import {before,describe,it} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT,"native")
const [{api,adminHeaders}] = directories()
const storeHeaders = {headers:{Authorization:"Bearer bob"}}
const storeHeadersWithCustomer = {headers:{Authorization:"Bearer alice"}}
const post = async (path,body) => (await api.post("/admin/"+path,body,adminHeaders)).data
const usRegion = {}, euRegion = {}, dkRegion = {}, product1 = {}, euCart = {}
const customer = {id:"alice"}

describe("Store product prices by tax context",()=>{
  before(async()=>{
    const {sales_channel:channel} = await post("sales-channels",{name:"Tax display"})
    const {api_key:key} = await post("api-keys",{title:"Tax display",type:"publishable"})
    await post("api-keys/"+key.id+"/sales-channels",{add:[channel.id]})
    for (const config of [storeHeaders,storeHeadersWithCustomer]) {
      config.headers["x-publishable-api-key"] = key.id
    }
    await api.get("/store/customers/me",storeHeadersWithCustomer)
    const {shipping_profile:profile} = await post("shipping-profiles",{name:"Tax display",type:"default"})
    for (const [region,currency_code,countries,is_tax_inclusive,automatic_taxes,rate] of [
      [usRegion,"usd",["us"],false,false,500],
      [euRegion,"eur",["it","de"],true,true,1000],
      [dkRegion,"dkk",["dk"],false,true,2000],
    ]) {
      await post("price-preferences",{attribute:"currency_code",value:currency_code,is_tax_inclusive:!is_tax_inclusive})
      Object.assign(region,(await post("regions",{name:currency_code,currency_code,countries,is_tax_inclusive,automatic_taxes})).region)
      await post("tax-rates",{id:"tax-"+currency_code,country:countries[0],code:"standard",name:"Standard",rate,is_default:true})
    }
    const prices = [[euRegion,45],[usRegion,100],[dkRegion,30]]
    for (const regional of [true,false]) {
      const {product} = await post("products",{
        title:regional?"Regional prices":"Currency prices",status:"published",shipping_profile_id:profile.id,
        sales_channels:[{id:channel.id}],
        variants:[{title:"Tax display",prices:prices.map(([region,amount])=>({
          amount,currency_code:region.currency_code,...(regional?{rules:{region_id:region.id}}:{})
        }))}]
      })
      if (regional) Object.assign(product1,product)
    }
    Object.assign(euCart,(await api.post("/store/carts",{region_id:euRegion.id,sales_channel_id:channel.id},storeHeaders)).data.cart)
  })
  cases({api,adminHeaders,storeHeaders,storeHeadersWithCustomer,customer,usRegion,euRegion,dkRegion,euCart,product1})
  it("rejects another shopper's cart and a mismatched region",async()=>{
    const path="/store/products?fields=*variants.calculated_price&cart_id="+euCart.id
    await api.get(path,{...storeHeadersWithCustomer,validateStatus:s=>s===404})
    await api.get(path+"&region_id="+dkRegion.id,{...storeHeaders,validateStatus:s=>s===400})
  })
})
