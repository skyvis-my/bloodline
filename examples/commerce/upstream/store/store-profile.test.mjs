import {describe,it} from "node:test"
import assert from "node:assert/strict"
import {shopper} from "../customers/shopper.mjs"
import {cases} from "./store-customers.mjs"

for(const name of ["market","medusa"]){
  const {api,storeHeaders,customer,jwt,options}=await shopper(name,"tony@start.com")
  describe(name+" storefront profile",()=>{
    cases({api,storeHeaders,createAuthenticatedCustomer:async()=>({customer,jwt})})
    if(name==="market") it("rejects identity changes without applying other fields",async()=>{
      const path="/store/customers/me"
      for(const invalid of [{email:"other@example.test"},{has_account:false},{subject:"alice"}]){
        await assert.rejects(api.post(path,{...invalid,first_name:"Changed"},options),e=>e.response?.status===400)
      }
      const current=(await api.get(path,options)).data.customer
      assert.equal(current.email,"tony@start.com")
      assert.notEqual(current.first_name,"Changed")
    })
    it("filters, updates and removes the current shopper's addresses",async()=>{
      const path="/store/customers/me/addresses"
      const first={address_name:"Home",company:"Example",first_name:"Tony",last_name:"Stark",address_1:"1 Main",city:"Austin",
        postal_code:"73301",country_code:"us",is_default_shipping:true}
      const created=await api.post(path,first,options)
      const id=created.data.customer.addresses[0].id
      assert.ok(id)
      await api.post(path,{...first,city:"Dallas",postal_code:"75201"},options)
      const list=async query=>(await api.get(path+query,options)).data
      const filtered=await list("?city=Austin&country_code=us")
      assert.equal(filtered.count,1)
      assert.equal(filtered.addresses[0].id,id)
      assert.equal(filtered.addresses[0].is_default_shipping,false)
      const page=await list("?limit=1&offset=1")
      assert.equal(page.count,2)
      assert.equal(page.addresses.length,1)
      await api.post(path+"/"+id,{city:"Houston",is_default_billing:true},options)
      const address=(await api.get(path+"/"+id,options)).data.address
      assert.equal(address.city,"Houston")
      assert.equal(address.address_name,"Home")
      assert.equal(address.company,"Example")
      assert.equal(address.first_name,"Tony")
      assert.equal(address.is_default_billing,true)
      if(name==="market"){
        for(const method of ["get","post","delete"]){
          await assert.rejects(api.request({method,url:path+"/"+id,headers:{Authorization:"Bearer alice"},
            data:method==="post"?{city:"Seattle"}:undefined}),e=>e.response?.status===404)
        }
      }
      const deleted=(await api.delete(path+"/"+id,options)).data
      assert.equal(deleted.deleted,true)
      assert.equal(deleted.parent.id,customer.id)
      assert.equal((await list("")).count,1)
    })
  })
}
