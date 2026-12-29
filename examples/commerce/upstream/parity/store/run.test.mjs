import {describe,beforeEach} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const fixture={
  name:"New store",
  supported_currencies:[
    { currency_code: "usd", is_default: true },
    { currency_code: "dkk" },
  ],
  default_sales_channel_id:"sc_12345"
}

for(const {name,api,adminHeaders} of directories()){
  describe(name+" admin stores",()=>{
    const store={}
    beforeEach(async()=>{
      const {status,data}=await api.get("/admin/stores",adminHeaders)
      assert.equal(status,200)
      const [seed]=data.stores
      if(name!=="market") assert.ok(seed?.id,"Medusa needs its default store")
      const uri=seed?"/admin/stores/"+seed.id:"/admin/stores"
      const response=(await api.post(uri,fixture,adminHeaders)).data.store
      assert.equal(response.name,fixture.name)
      Object.assign(store,{id:response.id})
    })
    cases({api,adminHeaders,store})
  })
}
