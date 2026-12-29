import {describe,it,afterEach} from "node:test"
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {readFileSync} from "node:fs"
import {directories} from "../currency/currency-fixture.mjs"
import {cases} from "./region-module.mjs"

function adapter({name,api,adminHeaders}){
  const created=new Set()
  const path="/admin/regions"
  async function call(operation,...args){
    try{
      if(name==="medusa"){
        return (await api.post("/admin/fixture-region-service",{operation,args},adminHeaders)).data.result
      }
      const [first,second]=args
      const id=first?.id??first
      switch(operation){
        case "listCountries":
          return JSON.parse(execFileSync("psql",["-XqAt","-v","ON_ERROR_STOP=1","-c",
            "SELECT json_agg(c ORDER BY iso_2) FROM market.country_catalog c"],{encoding:"utf8"}))
        case "createRegions": return (await api.post(path,first,adminHeaders)).data.region
        case "retrieveRegion": return (await api.get(path+"/"+id,adminHeaders)).data.region
        case "updateRegions": return (await api.post(path+"/"+id,second,adminHeaders)).data.region
        case "deleteRegions": return (await api.delete(path+"/"+id,adminHeaders)).data
        default: throw Error("Unsupported operation")
      }
    }catch(error){
      if(error.response?.data?.message) throw Error(error.response.data.message)
      throw error
    }
  }
  const service={
    listCountries:(...args)=>call("listCountries",...args),
    async createRegions(input){
      const region=await call("createRegions",input)
      created.add(region.id)
      return region
    },
    retrieveRegion:(...args)=>call("retrieveRegion",...args),
    updateRegions:(...args)=>call("updateRegions",...args),
    async deleteRegions(id){await call("deleteRegions",id);created.delete(id)}
  }
  return {service,cleanup:async()=>{for(const id of created) await service.deleteRegions(id)}}
}

const stores=directories()
const clients=stores.map(adapter)
for(const [index,{service,cleanup}] of clients.entries()){
  describe(stores[index].name+" region module",()=>{
    afterEach(cleanup)
    cases(service)
  })
}

const fields=rows=>rows.map(({iso_2,iso_3,num_code,name,display_name})=>
  ({iso_2,iso_3,num_code,name,display_name})).sort((a,b)=>a.iso_2.localeCompare(b.iso_2))
it("matches every country including zero-padded numeric codes across both catalogs",async()=>{
  const rows=await Promise.all(clients.map(async c=>fields(await c.service.listCountries({},{}))))
  assert.equal(rows[0].length,250)
  assert.deepEqual(rows[0],rows[1])
})
it("returns the assigned country metadata through both Store and Admin reads",async()=>{
  const results=[]
  for(const [i,{api,name,adminHeaders}] of stores.entries()){
    const {service,cleanup}=clients[i]
    try{
      const {id}=await service.createRegions({name:"Country test",currency_code:"usd",countries:["af","ca","ax"]})
      const {key}=JSON.parse(readFileSync(process.env.FIXTURE))
      const headers=name==="market"?{Authorization:"Bearer alice"}:{"x-publishable-api-key":key}
      const store=(await api.get("/store/regions/"+id,{headers})).data.region
      const admin=(await api.get("/admin/regions/"+id,adminHeaders)).data.region
      assert.equal(store.countries.length,3)
      assert.deepEqual(fields(store.countries),fields(admin.countries))
      results.push(fields(store.countries))
    }finally{await cleanup()}
  }
  assert.deepEqual(results[0],results[1])
})
