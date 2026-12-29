import {describe,before,after} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const email="admin@medusa.js"
const names={first_name:"Admin",last_name:"User"}

// The original suite seeds its actor with createAdminUser, which writes through
// the user and auth modules. Neither parity server offers module access, so each
// seed uses the staff create path that the server actually exposes.
async function seed({name,api,adminHeaders}){
  if(name==="market"){
    const {status,data}=await api.post("/admin/users",
      {id:"usr-admin-parity",email,role:"admin",...names},adminHeaders)
    assert.equal(status,200)
    return data.user
  }
  // Medusa has no admin user create route. Staff arrive from an invite that the
  // invitee redeems after registering a password of their own. Its invite
  // validator is strict and takes no role, so only the address is sent.
  const {data:{invite}}=await api.post("/admin/invites",{email},adminHeaders)
  assert.ok(invite?.token,"Medusa shows the invite token to the granting actor")
  const {data:{token}}=await api.post("/auth/user/emailpass/register",
    {email,password:"somepassword"})
  const accepted=await api.post(`/admin/invites/accept?token=${invite.token}`,
    names,{headers:{authorization:`Bearer ${token}`}})
  assert.equal(accepted.status,200)
  return accepted.data.user
}

for(const store of directories()){
  const user={}
  let created
  describe(store.name+" admin users",()=>{
    before(async()=>{
      Object.assign(user,await seed(store))
      created=user.id
    })
    after(async()=>{
      if(!created) return
      const id=created
      created=undefined
      await store.api.delete(`/admin/users/${id}`,store.adminHeaders)
    })
    cases({api:store.api,adminHeaders:store.adminHeaders,user})
  })
}
