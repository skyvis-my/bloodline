import assert from "node:assert/strict"
import {directories} from "../currency/currency-fixture.mjs"
import {compare,timer} from "../paired.mjs"

await compare(directories(),async({api,adminHeaders},index)=>{
  const {times,measure}=timer()
  const path="/admin/stock-locations"
  const name="Warehouse "+index
  const {stock_location:site}=await measure("create",()=>api.post(path,{name},adminHeaders))
  assert.equal(site.name,name)
  assert.ok(site.id)
  const url=path+"/"+site.id
  const rename={name:name+" South"}
  const changed=await measure("update",()=>api.post(url,rename,adminHeaders))
  assert.equal(changed.stock_location.name,rename.name)
  const read=await measure("detail",()=>api.get(url,adminHeaders))
  assert.equal(read.stock_location.id,site.id)
  assert.equal(read.stock_location.name,rename.name)
  times.total=times.create+times.update+times.detail
  return times
})
