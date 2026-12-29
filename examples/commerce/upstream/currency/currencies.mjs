import assert from "node:assert/strict"
import {directories} from "./currency-fixture.mjs"
import {compare,timer} from "../paired.mjs"

await compare(directories(),async({api,adminHeaders})=>{
  const {times,measure}=timer()
  const get=(key,suffix)=>measure(key,()=>api.get("/admin/currencies"+suffix,adminHeaders))
  const list=await get("list","?order=code")
  assert.equal(list.currencies.length,128)
  assert.equal(list.count,128)
  const codes=list.currencies.map(c=>c.code)
  assert.deepEqual(codes,[...new Set(codes)].sort())
  const search=await get("search","?q=Haitian")
  assert.deepEqual(search.currencies.map(c=>c.code),["htg"])
  const {currency}=await get("detail","/htg")
  assert.equal(currency.name,"Haitian Gourde")
  assert.equal(currency.decimal_digits,2)
  times.total=times.list+times.search+times.detail
  return times
})
