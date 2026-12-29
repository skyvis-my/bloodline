import {describe,it,beforeEach} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./admin-regions.mjs"
import {setup} from "./region-setup.mjs"

for(const store of await setup()){
  const {api,adminHeaders,region2,name}=store
  const path="/admin/regions"
  describe(name+" admin regions",()=>{
    beforeEach(async t=>{
      if(t.name.includes("countries exists")) await api.post(path+"/"+region2.id,{countries:["us"]},adminHeaders)
    })
    cases(store)
    it("requires the duplicate-country error and rolls back the attempted creation",async()=>{
      const prefs=async()=>(await api.get("/admin/price-preferences",adminHeaders)).data.price_preferences.map(p=>p.id).sort()
      const before=await prefs()
      await assert.rejects(api.post(path,{name:"Overlapping",currency_code:"usd",countries:["us"]},adminHeaders),
        e=>e.response?.status===400 && e.response.data.message==='Countries with codes: "us" are already assigned to a region')
      assert.equal((await api.get(path+"?q=Overlapping",adminHeaders)).data.count,0)
      assert.deepEqual(await prefs(),before)
    })
    if(name==="market") it("isolates region edits and releases assignments and preferences on deletion",async()=>{
      const edit=path+"/"+store.region1.id
      await assert.rejects(api.post(edit,{name:"Losing edit",countries:["ca","us"]},adminHeaders),
        e=>e.response?.status===400 && e.response.data.message==='Countries with codes: "us" are already assigned to a region')
      assert.equal((await api.get(edit,adminHeaders)).data.region.name,"New test")
      await api.post(edit,{countries:["ca","gb"]},adminHeaders)
      const kept=await api.post(edit,{countries:["gb"]},adminHeaders)
      assert.deepEqual(kept.data.region.countries.map(c=>c.iso_2),["gb"])
      await api.post(path,{name:"Canada",currency_code:"cad",countries:["ca"]},adminHeaders)
      const headers={headers:{Authorization:"Bearer second-admin"}}
      await assert.rejects(api.get(path,{headers:{Authorization:"Bearer alice"}}),e=>e.response?.status===403)
      await assert.rejects(api.get(path+"/"+region2.id,headers),e=>e.response?.status===404)
      const body={name:"Other",currency_code:"usd",countries:["us"],automatic_taxes:false}
      const {data:{region}}=await api.post(path,body,headers)
      assert.equal(region.automatic_taxes,false)
      assert.deepEqual(region.countries.map(c=>c.iso_2),["us"])
      await api.delete(path+"/"+region.id,headers)
      assert.ok(!(await api.get("/admin/price-preferences",headers)).data.price_preferences.some(p=>p.value===region.id))
      await api.post(path,body,headers)
    })
  })
}
