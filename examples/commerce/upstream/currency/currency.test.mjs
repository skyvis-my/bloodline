import {describe,it} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./admin-currencies.mjs"
import {directories} from "./currency-fixture.mjs"

const stores=directories()
for(const store of stores) describe(store.name+" admin currency catalog",()=>cases(store))
it("matches every catalog entry and precision across both servers",async()=>{
  const catalogs=await Promise.all(stores.map(async({api,adminHeaders})=>{
    const {data}=await api.get("/admin/currencies?order=code",adminHeaders)
    return data.currencies.map(({code,name,symbol,symbol_native,decimal_digits,rounding})=>
      ({code,name,symbol,symbol_native,decimal_digits,rounding}))
  }))
  assert.deepEqual(catalogs[0],catalogs[1])
})
it("checks Market catalog access, field selection and empty windows",async()=>{
  const {api,adminHeaders}=stores[0]
  const path="/admin/currencies"
  for(const suffix of ["","/usd"])
    await assert.rejects(api.get(path+suffix,{headers:{Authorization:"Bearer alice"}}),e=>e.response?.status===403)
  const get=async suffix=>(await api.get(path+suffix,adminHeaders)).data
  assert.deepEqual(await get("/jpy?fields=code,decimal_digits"),{currency:{code:"jpy",decimal_digits:0}})
  assert.deepEqual(await get("?code[]=jpy&code[]=usd&order=-code&fields=code&limit=1"),
    {currencies:[{code:"usd"}],count:2,limit:1,offset:0})
  assert.deepEqual(await get("?q=haitian&offset=3"),{currencies:[],count:1,offset:3,limit:200})
  for(const query of ["?order=private","?q=one&q=two","?fields=tenant","?offset=-1"])
    await assert.rejects(get(query),e=>e.response?.status===400)
  await assert.rejects(get("/zzz"),e=>e.response?.status===404)
})
