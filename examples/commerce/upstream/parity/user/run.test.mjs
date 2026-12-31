import {describe,before,after} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const email="admin@medusa.js"
const names={first_name:"Admin",last_name:"User"}

// The original suite seeds its actor with createAdminUser, which writes through
// the user and auth modules. Neither parity server offers module access, so each
// seed reaches it through the routes that server actually exposes.
async function seedNative({api,adminHeaders}){
  const {status,data}=await api.post("/admin/users",
    {id:"usr-admin-parity",email,role:"admin",...names},adminHeaders)
  assert.equal(status,200)
  // createAdminUser persists an emailpass credential, which is the state the
  // auth-providers and reset-password bodies assume. The native create route
  // stores the row only, so the link is stated here; the after() hook drops it
  // again when it deletes the user through the staff-linked identity.
  const {data:{providers}}=await api.post(`/admin/users/${data.user.id}/auth-providers`,
    {add:["emailpass"],remove:[]},adminHeaders)
  const linked=providers?.map((p)=>typeof p==="string"?p:p?.provider)
  assert.deepEqual(linked,["emailpass"],"native seed needs one emailpass link")
  return data.user
}

async function seed({name,api,adminHeaders}){
  if(name==="market") return seedNative({api,adminHeaders})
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
