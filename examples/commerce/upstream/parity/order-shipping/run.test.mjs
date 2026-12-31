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
  // The admin order read defaults to scalar totals only, so the suite asks for the two relations the
  // pinned case reads: the shipping method that carries shipping_option_id and the address country
  // that selects the applicable zones. A starred field keeps the defaults and expands the relation.
  const order=await detail("fields=*shipping_address,*shipping_methods")
  const admin=async(path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data
  // Market only seeds the retail channel in the paired parity profile, and the location channel
  // attach 404s on an unknown channel, so the suite mints the fixed id it addresses. Every order in
  // this file shares one database, so a live row is expected.
  const mint=async(path,body)=>(await api.post("/admin/"+path,body,
    {...adminHeaders,validateStatus:status=>status<300||status===409})).data
  await mint("sales-channels",{id:"retail",name:"Shipping retail",kind:"retail",currency:"usd"})
  async function option(name,countries){
    // Market files a fulfillment set against the location country and refuses a country-less one,
    // so the depot carries its zone's first destination as the address country.
    const {stock_location:location}=await admin("stock-locations",
      {name,address:{address_1:"1 "+name+" Street",country_code:countries[0]}})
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
