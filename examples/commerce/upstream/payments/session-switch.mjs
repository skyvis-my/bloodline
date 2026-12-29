import assert from "node:assert/strict"
import {payments} from "./payment-fixture.mjs"
import {compare,timer} from "../paired.mjs"

const stores=[]
for(const name of ["market","medusa"]) stores.push(await payments(name))
await compare(stores,async({api,createPaymentSession,storeHeaders})=>{
  const {paymentCollection,paymentSession}=await createPaymentSession("pp_system_default")
  const path="/store/payment-collections/"+paymentCollection.id+"/payment-sessions"
  const {measure,times}=timer()
  const ids=new Set([paymentSession.id])
  for(const [key,provider_id] of [["switch","pp_pending-auth_pending-auth"],["restore","pp_system_default"]]){
    const {payment_collection:collection}=await measure(key,()=>api.post(path,{provider_id},storeHeaders))
    assert.equal(collection.id,paymentCollection.id)
    assert.equal(collection.payment_sessions.length,1)
    const [session]=collection.payment_sessions
    assert.equal(session.status,"pending")
    assert.equal(session.provider_id,provider_id)
    assert.equal(session.amount,150)
    assert.ok(!ids.has(session.id))
    ids.add(session.id)
  }
  times.total=times.switch+times.restore
  return times
})
