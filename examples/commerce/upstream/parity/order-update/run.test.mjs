import {beforeEach,describe,it} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {orderCheckout} from "../order-read/checkout.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const native=process.env.COMMERCE_SUBJECT==="native"

// The shared checkout attaches the fixed retail channel to the depot but only seeds it under the
// native subject, so an unselected run reaches the attach with no channel to name and 404s before
// any case runs. Both ids are fixed, so a repeat create from a sibling suite is expected here.
async function seedRetail({api,adminHeaders,storeHeaders}){
  const mint=async(path,body)=>(await api.post("/admin/"+path,body,{
    ...adminHeaders,headers:{...adminHeaders.headers,"Idempotency-Key":randomUUID()},
    validateStatus:status=>status<300||status===409})).data
  await mint("sales-channels",{id:"retail",name:"Order retail",kind:"retail",currency:"usd"})
  await mint("stock-locations",{id:"order-depot",name:"Order depot",country:"us"})
  if(!native) return
  const {api_key:key}=await mint("api-keys",{title:"Order updates",type:"publishable"})
  if(key?.id&&!storeHeaders.headers["x-publishable-api-key"]){
    await mint("api-keys/"+key.id+"/sales-channels",{add:["retail"]})
    storeHeaders.headers["x-publishable-api-key"]=key.id
  }
}

for(const server of directories()){
  if(server.name!=="market") continue
  const {api,storeHeaders}=server
  await seedRetail(server)
  const checkout=await orderCheckout(server)
  const order={}
  const adminHeaders={headers:{...server.adminHeaders.headers}}
  // An order update is a guarded command, so it needs the key the original suite never carries.
  // One key per test lets the request below replay instead of applying the same edit twice.
  const rekey=()=>adminHeaders.headers["Idempotency-Key"]=randomUUID()
  rekey()
  describe("Admin order updates",()=>{
    beforeEach(async()=>{
      const {detail}=await checkout()
      Object.assign(order,await detail("fields=+email,*shipping_address,*billing_address"))
      rekey()
    })
    cases({api,adminHeaders,order})
    it("rolls back mixed updates and records each changed field once on replay",async()=>{
      const path="/admin/orders/"+order.id
      const changes=async()=>(await api.get(path+"/changes",server.adminHeaders)).data.order_changes
      const shopper=async()=>(await api.get("/store/orders/"+order.id,storeHeaders)).data.order
      const before=await shopper()
      const patch={email:"updated@example.test",shipping_address:{city:"Albany"}}
      await api.post(path,{...patch,billing_address:{country_code:"ca"}},{
        headers:{...adminHeaders.headers,"Idempotency-Key":randomUUID()},validateStatus:s=>s===400})
      assert.deepEqual(await changes(),[])
      assert.deepEqual(await shopper(),before)
      await api.post(path,patch,adminHeaders)
      await api.post(path,patch,adminHeaders)
      const saved=await shopper()
      assert.equal(saved.shipping_address.city,"Albany")
      assert.equal(saved.shipping_address.address_2,before.shipping_address.address_2)
      assert.equal(saved.email,patch.email)
      assert.equal(saved.total,before.total)
      assert.deepEqual(saved.billing_address,before.billing_address)
      assert.equal((await changes()).length,2)
    })
  })
}
