import assert from "node:assert/strict"
import {mkdirSync,writeFileSync} from "node:fs"
import {dirname} from "node:path"
import {directories} from "../currency/currency-fixture.mjs"
import {compare,timer} from "../paired.mjs"

const provider="manual_test-provider"
const raw=process.env.MARKET_RAW_OUT
const held=reply=>reply.stock_location.fulfillment_providers.map(row=>row.id)
const filed=reply=>reply.fulfillment_providers.map(row=>row.id)

async function journey(){
  await compare(directories(),async({api,adminHeaders},index)=>{
    const {times,measure}=timer()
    const path="/admin/stock-locations"
    const {data:{stock_location:site}}=await api.post(path,{name:"Dock "+index},adminHeaders)
    assert.ok(site.id)
    const link=path+"/"+site.id+"/fulfillment-providers?fields=id,*fulfillment_providers"
    const scoped="/admin/fulfillment-providers?stock_location_id="+site.id
    const added=await measure("attach",()=>api.post(link,{add:[provider]},adminHeaders))
    assert.equal(added.stock_location.id,site.id)
    assert.deepEqual(held(added),[provider])
    assert.equal(added.stock_location.fulfillment_providers[0].is_enabled,true)
    const found=await measure("filter",()=>api.get(scoped,adminHeaders))
    assert.deepEqual(filed(found),[provider])
    assert.equal(found.fulfillment_providers[0].is_enabled,true)
    const dropped=await measure("detach",()=>api.post(link,{remove:[provider]},adminHeaders))
    assert.deepEqual(held(dropped),[])
    const gone=await measure("verify",()=>api.get(scoped,adminHeaders))
    assert.deepEqual(filed(gone),[])
    await api.delete(path+"/"+site.id,adminHeaders)
    times.total=times.attach+times.filter+times.detach+times.verify
    return times
  }, result=>{
    if (raw) {
      mkdirSync(dirname(raw),{recursive:true})
      writeFileSync(raw,result+"\n",{flag:"wx"})
    }
    console.log(result)
  })
}

await journey()
