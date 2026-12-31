import {describe,before, beforeEach,it} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./admin-locations.mjs"
import {directories} from "../currency/currency-fixture.mjs"

for(const store of (process.env.COMMERCE_SUBJECT==="native" ? directories().slice(0,1) : directories())){
  const {api,name,adminHeaders}=store
  const path="/admin/stock-locations"
  const location1={},location2={},salesChannel1={},salesChannel2={}
  const seed=async(target,n)=>{
    const body={name:"Test Location "+n,address:{address_1:"Test Address",country_code:"US"}}
    const {data}=await api.post(path,body,adminHeaders)
    Object.assign(target,data.stock_location)
  }
  describe(name+" Admin stock locations",()=>{
    before(async()=>{
      await seed(location1,1)
      await seed(location2,2)
      for(const [target,id] of [[salesChannel1,"retail"],[salesChannel2,"wholesale"]]){
        if(name==="market" && process.env.COMMERCE_SUBJECT!=="native") target.id=id
        else Object.assign(target,(await api.post("/admin/sales-channels",{name:id},adminHeaders)).data.sales_channel)
      }
    })
    beforeEach(async t=>{
      if(t.name==="should remove sales channels from a location"){
        await api.post(path+"/"+location1.id+"/sales-channels?fields=*sales_channels",
          {add:[salesChannel1.id,salesChannel2.id]},adminHeaders)
      }
      if(["should throw a validation error on wrong input","should successfully delete stock location associations","should update stock location name"].includes(t.name)){
        await seed(location1,1)
      }
    })
    const Modules={FULFILLMENT:"fulfillment"}
    const getContainer=()=>({resolve(key){
      assert.equal(key,Modules.FULFILLMENT)
      return {async listFulfillmentSets(){
        if(name==="market") return (await api.get("/admin/fulfillment-sets",adminHeaders)).data.warehouses
        return (await api.get("/admin/fixture-location-service",adminHeaders)).data.sets
      }}
    }})
    cases({api,adminHeaders,location1,location2,salesChannel1,salesChannel2,getContainer,Modules})
    if(name==="market") it("retains filtered counts beyond the last page and rejects unknown filters",async()=>{
      const {data}=await api.get(path+"?name=Test%20Location%202&offset=2",adminHeaders)
      assert.equal(data.count,1)
      assert.deepEqual(data.stock_locations,[])
      await assert.rejects(api.get(path+"?unknown=x",adminHeaders),e=>e.response?.status===400)
    })
  })
}
