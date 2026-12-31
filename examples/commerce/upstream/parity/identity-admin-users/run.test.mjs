import {describe,before} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The one case here removes the actor's own seat, so `user` is the authenticated actor's own
// directory record (the same subject adminHeaders signs in as), not a separate staff account.
// Upstream's outer beforeAll makes `user` the actor; deleting that id returns 400
// "A user cannot delete itself" on both servers. The self-delete is refused, so no cleanup is due.
for(const {name,api,adminHeaders} of directories()){
  const user={}
  describe(name+" admin identity lifecycle",()=>{
    before(async()=>{
      const {data}=await api.get("/admin/users/me",adminHeaders)
      Object.assign(user,data.user)
      assert.ok(user.id,"the actor needs its own user id to self-delete")
    })
    cases({api,adminHeaders,user})
  })
}
