import {describe,beforeEach,afterEach} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for(const store of directories()){
  const {api,name,adminHeaders}=store
  const taxRegion={}
  let parentId
  describe(name+" Admin tax regions",()=>{
    beforeEach(async()=>{
      const {data:{tax_region:parentRegion}}=await api.post(
        "/admin/tax-regions",
        {
          country_code: "us",
          provider_id: "tp_system",
        },
        adminHeaders
      )
      parentId=parentRegion.id
      const {data:{tax_region}}=await api.post(
        "/admin/tax-regions",
        {
          country_code: "us",
          province_code: "tx",
          parent_id: parentRegion.id,
          metadata: { test: "created" },
        },
        adminHeaders
      )
      Object.assign(taxRegion,tax_region)
    })
    afterEach(async()=>{
      if (!parentId) return
      const id=parentId
      parentId=undefined
      await api.delete(`/admin/tax-regions/${id}`,adminHeaders)
    })
    cases({api,adminHeaders,taxRegion})
  })
}
