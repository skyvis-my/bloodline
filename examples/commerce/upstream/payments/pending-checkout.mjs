import assert from "node:assert/strict"
import {payments} from "./payment-fixture.mjs"
import {compare,timer} from "../paired.mjs"

const provider_id="pp_pending-auth_pending-auth"
const stores=[]
for(const name of ["market","medusa"]){
  const fixture=await payments(name)
  await fixture.api.post("/admin/regions/"+fixture.pendingRegion,
    {payment_providers:["pp_system_default",provider_id]},fixture.adminHeaders)
  stores.push(fixture)
}
await compare(stores,async({api,createCart,pendingRegion,storeHeaders,adminHeaders})=>{
  const cart=await createCart(pendingRegion,true)
  const {data:{payment_collection}}=await api.post("/store/payment-collections",{cart_id:cart.id},storeHeaders)
  await api.post("/store/payment-collections/"+payment_collection.id+"/payment-sessions",{provider_id},storeHeaders)
  const {measure,times}=timer()
  const result=await measure("complete",()=>api.post("/store/carts/"+cart.id+"/complete",{},storeHeaders))
  assert.equal(result.type,"order")
  const path="/admin/orders/"+result.order.id
  const {order}=await measure("read",()=>api.get(path+
    "?fields=+payment_status,*payment_collections,*payment_collections.payment_sessions,*payment_collections.payments",adminHeaders))
  assert.equal(order.payment_status,"awaiting")
  const [collection]=order.payment_collections
  assert.equal(collection.id,payment_collection.id)
  assert.equal(collection.payments.length,0)
  const [session]=collection.payment_sessions
  assert.equal(session.status,"pending_authorization")
  const poll=await measure("poll",()=>api.post(path+"/payment-sessions/authorize?fields=+payment_status",
    {payment_session_id:session.id},adminHeaders))
  assert.equal(poll.is_authorized,false)
  assert.equal(poll.order.payment_status,"awaiting")
  assert.equal(poll.order.id,result.order.id)
  times.total=times.complete+times.read+times.poll
  return times
})
