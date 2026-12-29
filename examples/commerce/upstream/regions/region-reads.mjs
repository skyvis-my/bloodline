import {setup} from "./region-setup.mjs"
import {compare,timer} from "../paired.mjs"
import assert from "node:assert/strict"
await compare(await setup(),async({api,adminHeaders,region1})=>{
  const {measure,times}=timer()
  const get=(key,url)=>measure(key,()=>api.get("/admin/regions"+url,adminHeaders))
  assert.equal((await get("list","")).count,2)
  const sorted=await get("search","?q=united&order=-currency_code")
  assert.deepEqual(sorted.regions.map(r=>r.currency_code),["usd","gbp"])
  assert.equal((await get("detail","/"+region1.id)).region.name,"United Kingdom")
  times.total=times.list+times.search+times.detail
  return times
})
