import {describe,beforeEach,after} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const reads=new Set([
  "should return all translation settings",
  "should return translation settings for a specific entity type"
])
const settings=[
  {entity_type:"product_variant",fields:["title"],is_active:true},
  {entity_type:"product_category",fields:["name","description"],is_active:true},
  {entity_type:"product_collection",fields:["title"],is_active:false}
]

async function reset({api,adminHeaders}){
  const {data}=await api.get("/admin/translations/settings",adminHeaders)
  const ids=Object.values(data.translation_settings).map((setting)=>setting.id)
  if(ids.length) await api.post("/admin/translations/settings/batch",{delete:ids},adminHeaders)
}

for(const store of directories()){
  describe(store.name+" admin translation settings",()=>{
    beforeEach(async({name})=>{
      await reset(store)
      if(reads.has(name)) await store.api.post("/admin/translations/settings/batch",{create:settings},store.adminHeaders)
    })
    after(async()=>await reset(store))
    cases(store)
  })
}
