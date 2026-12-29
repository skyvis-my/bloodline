import {describe,before} from "node:test"
import {cases as providers} from "./admin-fulfillment-providers.mjs"
import {cases as links} from "./admin-stock-location-providers.mjs"
import {directories} from "../currency/currency-fixture.mjs"

for(const {api,name,adminHeaders} of directories()){
  for(const [label,cases] of [["provider listing",providers],["location links",links]]){
    const location={}
    describe(name+" Admin "+label,()=>{
      before(async()=>{
        const {data}=await api.post("/admin/stock-locations",{name:"Test location"},adminHeaders)
        Object.assign(location,data.stock_location)
      })
      cases({api,adminHeaders,location})
    })
  }
}
