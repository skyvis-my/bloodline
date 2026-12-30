import {describe,it} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {orderCheckout} from "../order-read/checkout.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for(const server of directories()){
  if(server.name!=="market") continue
  const {api,adminHeaders}=server
  const checkout=await orderCheckout(server,1)
  const {detail,inventory}=await checkout()
  const order=await detail()
  const admin=async(path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data
  async function option(name,countries){
    const {stock_location:location}=await admin("stock-locations",{name})
    const root="stock-locations/"+location.id
    await admin(root+"/sales-channels",{add:["retail"]})
    await admin(root+"/fulfillment-providers",{add:["manual_manual"]})
    const {shipping_profile:profile}=await admin("shipping-profiles",{name,type:"default"})
    const {stock_location:linked}=await admin(root+"/fulfillment-sets?fields=*fulfillment_sets",{name,type:"shipping"})
    const {fulfillment_set:set}=await admin("fulfillment-sets/"+linked.fulfillment_sets[0].id+"/service-zones",
      {name,geo_zones:countries.map(country_code=>({type:"country",country_code}))})
    const {shipping_option:method}=await admin("shipping-options",{
      name,service_zone_id:set.service_zones[0].id,shipping_profile_id:profile.id,
      provider_id:"manual_manual",price_type:"flat",prices:[{currency_code:"usd",amount:500}],
      type:{label:name,description:name,code:name},
    })
    return {method,location}
  }
  const first=await option("domestic",["us"])
  const second=await option("international",["us","ca"])
  await option("europe",["de"])
  describe("Admin shipping options for an existing order",()=>{
    cases({api,adminHeaders,order,so1:first.method,so2:second.method})
    it("limits replenishment to options served by the stocked location",async()=>{
      await admin("inventory-items/"+inventory.id+"/location-levels",{location_id:first.location.id,stocked_quantity:1})
      const {data:{shipping_options:options}}=await api.get("/admin/orders/"+order.id+"/shipping-options",adminHeaders)
      assert.equal(options.find(o=>o.id===first.method.id).insufficient_inventory,false)
      assert.equal(options.find(o=>o.id===second.method.id).insufficient_inventory,true)
    })
  })
}
