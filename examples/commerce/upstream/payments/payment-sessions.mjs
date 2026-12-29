import assert from "node:assert/strict"
import {payments} from "./payment-fixture.mjs"
import {compare,timer} from "../paired.mjs"

const stores=[]
for(const name of ["market","medusa"]) stores.push(await payments(name))
await compare(stores,async({api,storeHeaders,regionWithProvider,providerId,createPaymentCollection})=>{
  const {paymentCollection}=await createPaymentCollection(regionWithProvider.id)
  const path="/store/payment-collections/"+paymentCollection.id+"/payment-sessions"
  const {measure,times}=timer()
  const result=await measure("create",()=>api.post(path,{provider_id:providerId},storeHeaders))
  const [session]=result.payment_collection.payment_sessions
  assert.equal(session.provider_id,providerId)
  assert.equal(session.status,"pending")
  assert.equal(session.amount,150)
  const update=client_data=>api.post(path+"/"+session.id,{client_data},storeHeaders)
  const first={browser_info:{language:"en-US"},payment_method:{type:"scheme"}}
  const initial=await measure("write",()=>update(first))
  assert.deepEqual(initial.payment_collection.payment_sessions[0].data.client,first)
  const patch={payment_method:null,details:{result:"ok"}}
  const merged=await measure("merge",()=>update(patch))
  const [changed]=merged.payment_collection.payment_sessions
  assert.equal(changed.id,session.id)
  assert.equal(changed.amount,150)
  assert.equal(changed.status,"pending")
  assert.deepEqual(changed.data.client,{...first,...patch})
  times.total=times.create+times.write+times.merge
  return times
})
