import {describe,it} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../currency/currency-fixture.mjs"
import {cases as create} from "./location-create.mjs"
import {cases as update} from "./location-update.mjs"
import {cases as address} from "./location-address.mts"

const path="/admin/stock-locations"
const stores=directories()
for(const {api,name,adminHeaders} of stores){
  const owners=new Map()
  async function call(operation,input){
    if(name==="medusa"){
      const {data}=await api.post("/admin/fixture-location-service",{operation,args:[input]},adminHeaders)
      return data.result
    }
    if(operation==="createStockLocations"){
      const {data}=await api.post(path,input,adminHeaders)
      if(Array.isArray(input)) return data.stock_locations
      const site=data.stock_location
      if(site.address) owners.set(site.address.id,site.id)
      return site
    }
    const {id,...patch}=input
    if(operation==="updateStockLocationAddresses"){
      const {data}=await api.post(path+"/"+owners.get(id),{address:patch},adminHeaders)
      return data.stock_location.address
    }
    return (await api.post(path+"/"+id,patch,adminHeaders)).data.stock_location
  }
  const service={
    createStockLocations:data=>call("createStockLocations",data),
    upsertStockLocations:data=>call("upsertStockLocations",data),
    updateStockLocationAddresses:data=>call("updateStockLocationAddresses",data)
  }
  for(const cases of [create,update,address]) describe(name+" "+cases.name+" locations",()=>cases(service))
}

it("rejects a bad batch without keeping the first site",async()=>{
  const {api,adminHeaders}=stores[0]
  const list=async()=>(await api.get(path,adminHeaders)).data.stock_locations
  const before=await list()
  await assert.rejects(api.post(path,[{name:"Valid"},{name:"Bad",address:{city:"Missing street"}}],adminHeaders),e=>e.response?.status===400)
  assert.deepEqual(await list(),before)
})
it("preserves address identity across partial updates and isolates tenants",async()=>{
  const {api,adminHeaders}=stores[0]
  const address={address_1:"Main",city:"Old",country_code:"US"}
  const site=(await api.post(path,{name:"North",address},adminHeaders)).data.stock_location
  const url=path+"/"+site.id
  await assert.rejects(api.post(url,{name:"Denied"},{headers:{Authorization:"Bearer second-admin"}}),e=>e.response?.status===404)
  await assert.rejects(api.post(path,{name:"Denied"},{headers:{Authorization:"Bearer alice"}}),e=>e.response?.status===403)
  await Promise.all([{address:{city:"New"}},{address:{phone:"123"}}].map(p=>api.post(url,p,adminHeaders)))
  const read=(await api.get(url,adminHeaders)).data.stock_location
  assert.equal(read.name,"North")
  assert.equal(read.country,"us")
  assert.deepEqual(read.address,{...address,id:site.address.id,city:"New",phone:"123"})
})
it("recognizes retries without creating new sites and rejects reordered batches",async()=>{
  const {api,adminHeaders}=stores[0]
  const keyed={headers:{...adminHeaders.headers,"Idempotency-Key":"site-batch"}}
  const data=[{name:"First"},{name:"Second"}]
  const post=async body=>(await api.post(path,body,keyed)).data
  const saved=await post(data)
  const list=async()=>(await api.get(path,adminHeaders)).data.stock_locations
  const before=await list()
  assert.deepEqual(await post(data),{decision:"replayed"})
  assert.deepEqual(await list(),before)
  for(const site of saved.stock_locations) assert.ok(before.some(row=>row.id===site.id))
  await assert.rejects(post([...data].reverse()),e=>e.response?.status===409)
  await assert.rejects(post({__critical_batch:data}),e=>e.response?.status===400)
  const raw={headers:{...adminHeaders.headers,"Content-Type":"application/json"}}
  await assert.rejects(api.post(path,'[{"name":"one","name":"two"}]',raw),e=>e.response?.status===400)
})
