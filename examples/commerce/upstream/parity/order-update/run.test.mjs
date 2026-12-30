import {beforeEach,describe,it} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {orderCheckout} from "../order-read/checkout.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for(const server of directories()){
  if(server.name!=="market") continue
  const {api,storeHeaders}=server
  const checkout=await orderCheckout(server)
  const order={}
  const adminHeaders={headers:{...server.adminHeaders.headers}}
  describe("Admin order updates",()=>{
    beforeEach(async()=>{
      const {detail}=await checkout()
      Object.assign(order,await detail())
      if(process.env.COMMERCE_ADAPTED==="1") adminHeaders.headers["Idempotency-Key"]=randomUUID()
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
