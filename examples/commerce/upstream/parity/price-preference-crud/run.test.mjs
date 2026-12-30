import {beforeEach,describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for(const {name,api,adminHeaders} of directories()){
  if(name!=="market") continue
  const path="/admin/price-preferences"
  const create=async body=>(await api.post(path,body,adminHeaders)).data.price_preference
  const pricePreference1={}
  describe("Admin region and currency price preferences",()=>{
    beforeEach(async()=>{
      // This suite runs in its own disposable database. Rebuild Medusa's
      // default currency preference alongside the two records in its snapshot.
      const {data}=await api.get(path,adminHeaders)
      for(const pref of data.price_preferences) await api.delete(path+"/"+pref.id,adminHeaders)
      await create({attribute:"currency_code",value:"eur",is_tax_inclusive:false})
      Object.assign(pricePreference1,await create({attribute:"region_id",value:"region-1",is_tax_inclusive:true}))
      await create({attribute:"currency_code",value:"EUR",is_tax_inclusive:true})
    })
    cases({api,adminHeaders,pricePreference1})
  })
}
