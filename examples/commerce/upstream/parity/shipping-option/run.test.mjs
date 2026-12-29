import {describe,before,beforeEach} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const RuleOperator={EQ:"eq",GT:"gt",GTE:"gte",LT:"lt",LTE:"lte",NE:"ne"}
const shippingOptionRule={operator:RuleOperator.EQ,attribute:"old_attr",value:"old value"}

for(const {api,name,adminHeaders} of directories()){
  describe(name+" Admin shipping option",()=>{
    const shippingProfile={},fulfillmentSet={},region={},type={},location={},location2={}
    const seeded=new Set()
    before(async()=>{
      const profile=await api.post("/admin/shipping-profiles",
        {name:"Test",type:"default"},adminHeaders)
      Object.assign(shippingProfile,profile.data.shipping_profile)
      const first=await api.post("/admin/stock-locations",{name:"Test location",address:{address_1:"1 Main Street",country_code:"us"}},adminHeaders)
      Object.assign(location,first.data.stock_location)
      const set=await api.post(
        `/admin/stock-locations/${location.id}/fulfillment-sets?fields=id,*fulfillment_sets`,
        {name:"Test",type:"shipping"},adminHeaders)
      Object.assign(location,set.data.stock_location)
      const second=await api.post("/admin/stock-locations",{name:"Test location 2"},adminHeaders)
      Object.assign(location2,second.data.stock_location)
      await api.post(`/admin/stock-locations/${location.id}/fulfillment-providers`,
        {add:["manual_test-provider"]},adminHeaders)
      const zone=await api.post(
        `/admin/fulfillment-sets/${location.fulfillment_sets[0].id}/service-zones`,
        {name:"Test",geo_zones:[{type:"country",country_code:"us"}]},adminHeaders)
      Object.assign(fulfillmentSet,zone.data.fulfillment_set)
      const created=await api.post("/admin/regions",
        {name:"Test region",currency_code:"eur",...(name==="market"?{}:{countries:["fr"]})},adminHeaders)
      Object.assign(region,created.data.region)
      const optionType=await api.post("/admin/shipping-option-types",
        {label:"Test",code:"test"},adminHeaders)
      Object.assign(type,optionType.data.shipping_option_type)
      const present=await api.get("/admin/shipping-options",adminHeaders)
      for(const option of present.data.shipping_options??[]) seeded.add(option.id)
    })
    // The original suite resets the database for every case, so the options each
    // case creates have to be removed again to keep the list counts unchanged.
    beforeEach(async()=>{
      const {data}=await api.get("/admin/shipping-options",adminHeaders)
      for(const option of data.shipping_options??[]){
        if(seeded.has(option.id)) continue
        await api.delete(`/admin/shipping-options/${option.id}`,adminHeaders).catch(()=>{})
      }
    })
    cases({api,adminHeaders,shippingProfile,fulfillmentSet,region,type,
      location,location2,shippingOptionRule,RuleOperator})
  })
}
