import {describe,beforeEach,afterEach} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const roleCase="should handle invite with non-existent role gracefully"

for(const {name,api,adminHeaders} of directories()){
  const invite={}
  const clear=async()=>{
    const {data}=await api.get("/admin/invites",adminHeaders)
    for(const row of data.invites??[]){
      await api.delete("/admin/invites/"+row.id,adminHeaders).catch(()=>{})
    }
  }
  describe(name+" Admin invites",()=>{
    beforeEach(async t=>{
      await clear()
      Object.assign(invite,(await api.post("/admin/invites",
        {email:"invite@medusa-commerce.com"},adminHeaders)).data.invite)
      if(t?.name===roleCase){
        // Upstream "Admin invites with roles" beforeEach (spec 244-272): create the
        // test roles and read the super admin role so the RBAC module is warm and
        // the bogus-role invite below validates to 400 instead of erroring.
        for(const [role,description] of [
          ["Product Viewer","Can view products"],
          ["Product Editor","Can edit products"],
        ]) await api.post("/rbac/roles",{name:role,description},adminHeaders)
        await api.get("/rbac/roles?id=role_super_admin",adminHeaders)
      }
    })
    afterEach(clear)
    cases({api,adminHeaders,invite})
  })
}
