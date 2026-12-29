import {describe,before,beforeEach,it} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const path="/admin/price-preferences"

function market({api,adminHeaders,pricePreference1}) {
  const list=async()=>(await api.get(path,adminHeaders)).data.price_preferences
  const create=async body=>(await api.post(path,body,adminHeaders)).data.price_preference
  it("keeps currency preferences on the registered currency and refuses a duplicate",async()=>{
    const created=await create({attribute:"currency_code",value:"usd",is_tax_inclusive:true})
    assert.deepEqual(created,{id:created.id,attribute:"currency_code",value:"usd",is_tax_inclusive:true})
    assert.deepEqual((await api.get(path+"/"+created.id,adminHeaders)).data.price_preference,created)
    await assert.rejects(api.post(path,{attribute:"currency_code",value:"usd",is_tax_inclusive:false},adminHeaders),
      e=>e.response?.status===409)
    const euro=await create({attribute:"currency_code",value:"EUR"})
    assert.equal(euro.is_tax_inclusive,false)
  })
  it("rejects unknown members and filters by attribute",async()=>{
    await assert.rejects(create({attribute:"region_id",value:"region-2",auto_collection:false}),
      e=>e.response?.status===400)
    await create({attribute:"currency_code",value:"usd",is_tax_inclusive:false})
    const {data}=await api.get(path+"?attribute=region_id",adminHeaders)
    assert.equal(data.count,1)
    assert.deepEqual(data.price_preferences.map(p=>p.id),[pricePreference1.id])
  })
  it("moves the preference and reports a missing update",async()=>{
    const moved=await api.post(path+"/"+pricePreference1.id,
      {attribute:"region_id",value:"region-2",is_tax_inclusive:false},adminHeaders)
    assert.equal(moved.data.price_preference.value,"region-2")
    await assert.rejects(api.post(path+"/pref-absent",{is_tax_inclusive:false},adminHeaders),
      e=>e.response?.status===404)
  })
  it("returns the deleted preference id and removes it from the list",async()=>{
    const created=await create({attribute:"region_id",value:"region-2",is_tax_inclusive:true})
    assert.deepEqual((await api.delete(path+"/"+created.id,adminHeaders)).data,
      {object:"price_preference",id:created.id,deleted:true})
    assert.deepEqual((await list()).map(p=>p.id),[pricePreference1.id])
    await assert.rejects(api.get(path+"/"+created.id,adminHeaders),e=>e.response?.status===404)
  })
  it("denies the storefront identity",async()=>{
    const shopper={headers:{Authorization:"Bearer alice"}}
    await assert.rejects(api.get(path,shopper),e=>e.response?.status===403)
    await assert.rejects(api.post(path,{attribute:"region_id",value:"region-2",is_tax_inclusive:true},shopper),
      e=>e.response?.status===403)
  })
}

for(const {api,adminHeaders,name} of directories()){
  const pricePreference1={}
  const list=async()=>(await api.get(path,adminHeaders)).data.price_preferences
  const create=async body=>(await api.post(path,body,adminHeaders)).data.price_preference
  describe(name+" admin price preferences",()=>{
    before(async()=>{
      if(name!=="market") return
      for(const [id,country] of [["region-1","us"],["region-2","ca"]])
        await api.post("/admin/regions",{id,name:"Preference "+id,country,currency:"usd",tax_bps:0},adminHeaders)
    })
    beforeEach(async()=>{
      for(const preference of await list()) await api.delete(path+"/"+preference.id,adminHeaders)
      Object.assign(pricePreference1,await create({attribute:"region_id",value:"region-1",is_tax_inclusive:true}))
    })
    cases({api,adminHeaders,pricePreference1})
    if(name==="market") market({api,adminHeaders,pricePreference1})
  })
}
