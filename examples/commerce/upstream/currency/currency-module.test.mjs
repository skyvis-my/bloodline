import {describe,it} from "node:test"
import assert from "node:assert/strict"
import {directories} from "./currency-fixture.mjs"
import {cases} from "./currency-module.mjs"

function adapter({name,api,adminHeaders}){
  async function call(operation,...args){
    try{
      if(name==="medusa"){
        const {data}=await api.post("/admin/fixture-currency-service",{operation,args},adminHeaders)
        return data.result
      }
      const [filter,{skip,take,select}={}]=args
      const detail=operation==="retrieveCurrency"
      const path="/admin/currencies"+(detail?"/"+encodeURIComponent(filter):"")
      const fields=select?.slice()
      if(fields?.includes("rounding")) fields.push("raw_rounding")
      const params={code:filter?.code,offset:skip,limit:take,fields:fields?.join(",")}
      const {data}=await api.get(path,{...adminHeaders,params})
      if(detail) return data.currency
      return operation==="listCurrencies"?data.currencies:[data.currencies,data.count]
    }catch(error){
      if(error.response?.data?.message) throw Error(error.response.data.message)
      throw error
    }
  }
  return {
    listCurrencies:(...args)=>call("listCurrencies",...args),
    listAndCountCurrencies:(...args)=>call("listAndCountCurrencies",...args),
    retrieveCurrency:(...args)=>call("retrieveCurrency",...args)
  }
}

const stores=directories()
const services=stores.map(adapter)
for(const [i,service] of services.entries()){
  describe(stores[i].name+" currency module",()=>cases(service))
}
it("preserves fractional Swiss franc rounding and precision",async()=>{
  const [market,medusa]=await Promise.all(services.map(s=>s.retrieveCurrency("CHF",{select:["code","rounding"]})))
  assert.equal(market.rounding,0.05)
  assert.deepEqual(market,medusa)
})
