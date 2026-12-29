import {describe,before} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for(const {api,name,adminHeaders} of directories()){
  describe(name+" Admin shipping option type",()=>{
    const type1={},type2={}
    before(async()=>{
      Object.assign(type1,(await api.post("/admin/shipping-option-types",
        {label:"Test1",code:"test1",description:"Test1 description"},adminHeaders)).data.shipping_option_type)
      Object.assign(type2,(await api.post("/admin/shipping-option-types",
        {label:"Test2",code:"test2",description:"Test2 description"},adminHeaders)).data.shipping_option_type)
    })
    cases({api,adminHeaders,type1,type2})
  })
}
