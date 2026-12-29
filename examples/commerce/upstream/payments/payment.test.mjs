import {Agent} from "node:http"
import {describe,it,before} from "node:test"
import assert from "node:assert/strict"
import {cases as replacements} from "./replace-sessions.mjs"
import {cases as pending} from "./pending-orders.mjs"
import {payments} from "./payment-fixture.mjs"
import {cases as updates} from "./update-payment-session.mjs"
import {cases as regions} from "./payment-session-region.mjs"

for(const name of ["market","medusa"]){
  const fixture=await payments(name)
  // Synchronous module calls can outlast the idle socket while the event loop is blocked.
  fixture.api.defaults.httpAgent=new Agent({keepAlive:false})
  describe(name+" pending orders",()=>{
    before(async()=>{
      await fixture.api.post("/admin/regions/"+fixture.pendingRegion,
        {payment_providers:["pp_system_default","pp_pending-auth_pending-auth"]},fixture.adminHeaders)
    })
    pending(fixture)
    if(name==="market") it("ignores shopper receipts and binds provider confirmation to the exact amount",async()=>{
      const {api,createCart,pendingRegion,storeHeaders,adminHeaders,Modules,getContainer}=fixture
      const cart=await createCart(pendingRegion,true)
      const {data:{payment_collection}}=await api.post("/store/payment-collections",{cart_id:cart.id},storeHeaders)
      const path="/store/payment-collections/"+payment_collection.id+"/payment-sessions"
      const {data}=await api.post(path,{provider_id:"pp_pending-auth_pending-auth"},storeHeaders)
      const {id}=data.payment_collection.payment_sessions[0]
      await api.post(path+"/"+id,{client_data:{payment_received:true}},storeHeaders)
      const {data:{order}}=await api.post("/store/carts/"+cart.id+"/complete",{},storeHeaders)
      const url="/admin/orders/"+order.id+"/payment-sessions/authorize"
      const body={payment_session_id:id}
      await assert.rejects(api.post(url,body,storeHeaders),e=>e.response?.status===403)
      await assert.rejects(api.post(url,{...body,payment_received:true},adminHeaders),e=>e.response?.status===400)
      const provider=getContainer().resolve(Modules.PAYMENT)
      await assert.rejects(provider.updatePaymentSession({id,currency_code:"usd",amount:0.01,
        data:{payment_received:true}}),/did not match session/)
      assert.equal((await api.post(url,body,adminHeaders)).data.is_authorized,false)
    })
  })
  describe(name+" payment sessions",()=>{
    replacements(fixture)
    if(name==="market") it("reconciles split refunds once and keeps the old capture separate from its successor",async()=>{
      const {api,storeHeaders,adminHeaders,createPaymentSession,Modules,getContainer}=fixture
      const {cart,paymentCollection,paymentSession}=await createPaymentSession()
      const provider=getContainer().resolve(Modules.PAYMENT)
      const payment_id=paymentSession.id
      await provider.authorizePaymentSession(payment_id,{})
      await provider.capturePayment({payment_id})
      const first={payment_id,amount:50,receipt:"provider-split-1"}
      await provider.refundPayment(first)
      await provider.refundPayment(first)
      await assert.rejects(provider.refundPayment({...first,amount:49}),/Receipt conflict/)
      await assert.rejects(provider.refundPayment({payment_id,amount:101}),/exceeds available balance/)
      await assert.rejects(provider.cancelPayment(payment_id),/exceeds available balance/)
      await assert.rejects(api.post("/store/carts/"+cart.id+"/complete",{},storeHeaders),e=>e.response?.status===412)
      await provider.refundPayment({payment_id,amount:100,receipt:"provider-split-2"})
      await provider.refundPayment(first)
      const path="/store/payment-collections/"+paymentCollection.id+"/payment-sessions"
      const {data}=await api.post(path,{provider_id:"pp_system_default"},storeHeaders)
      const successor=data.payment_collection.payment_sessions[0]
      assert.notEqual(successor.id,payment_id)
      await provider.authorizePaymentSession(successor.id,{})
      await provider.capturePayment({payment_id:successor.id})
      const {data:history}=await api.get("/admin/payment-collections/"+paymentCollection.id,adminHeaders)
      assert.equal(history.payment_collection.captured_amount,15000)
      assert.equal(history.payment_collection.payments.length,2)
      assert.deepEqual(history.payment_collection.reversals.map(r=>r.amount),[5000,10000])
      const detail="/admin/payment-collections/"+paymentCollection.id
      await assert.rejects(api.get(detail,storeHeaders),e=>e.response?.status===403)
      await assert.rejects(api.get(detail,{headers:{Authorization:"Bearer second-admin"}}),e=>e.response?.status===404)
      assert.deepEqual(history.payment_collection.payment_sessions.map(s=>s.id),[successor.id])
    })
    if(name==="market") it("serializes provider switches and replays a keyed selection without replacing it",async()=>{
      const {api,storeHeaders,createPaymentSession,Modules,getContainer}=fixture
      const {paymentCollection,paymentSession}=await createPaymentSession()
      const url="/store/payment-collections/"+paymentCollection.id+"/payment-sessions"
      const module=getContainer().resolve(Modules.PAYMENT)
      const list=()=>module.listPaymentSessions({payment_collection_id:paymentCollection.id})
      const select=async(provider_id,headers=storeHeaders)=>
        (await api.post(url,{provider_id},headers)).data.payment_collection.payment_sessions[0]
      const keyed={headers:{...storeHeaders.headers,"Idempotency-Key":"repeat-selection"}}
      const selected=await select("pp_pending-auth_pending-auth",keyed)
      assert.notEqual(selected.id,paymentSession.id)
      const retry=await api.post(url,{provider_id:selected.provider_id},keyed)
      assert.equal(retry.data.decision,"replayed")
      assert.deepEqual((await list()).map(s=>s.id),[selected.id])
      const choices=await Promise.all([select("pp_system_default"),select("pp_pending-auth_pending-auth")])
      assert.notEqual(choices[0].id,choices[1].id)
      const surviving=await list()
      assert.equal(surviving.length,1)
      assert.ok(choices.some(s=>s.id===surviving[0].id))
      await assert.rejects(api.post(url+"/"+selected.id,{client_data:{late:true}},storeHeaders),e=>e.response?.status===404)
    })
    if(name==="market") it("carries a matching system authorization through checkout",async()=>{
      const {api,storeHeaders,createPaymentSession,Modules,getContainer}=fixture
      const {cart,paymentSession}=await createPaymentSession()
      await getContainer().resolve(Modules.PAYMENT).authorizePaymentSession(paymentSession.id,{})
      const {data}=await api.post("/store/carts/"+cart.id+"/complete",{},storeHeaders)
      assert.equal(data.order.payment,"authorized")
    })
    updates({...fixture,providerId:"pp_pending-auth_pending-auth",
      createPaymentSession:()=>fixture.createPaymentSession("pp_pending-auth_pending-auth")})
    if(name==="market") it("isolates shopper data and refuses a different owner",async()=>{
      const {api,storeHeaders,createPaymentSession}=fixture
      const {paymentCollection,paymentSession}=await createPaymentSession()
      const url="/store/payment-collections/"+paymentCollection.id+"/payment-sessions/"+paymentSession.id
      const body={client_data:{payment_received:true}}
      await assert.rejects(api.post(url,body,{headers:{Authorization:"Bearer bob"}}),e=>e.response?.status===404)
      const {data}=await api.post(url,body,storeHeaders)
      assert.deepEqual(data.payment_collection.payment_sessions[0].data,{client:body.client_data})
    })
    if(name==="market") it("prevents duplicate promises and freezes client fields after capture",async()=>{
      const {api,storeHeaders,adminHeaders,createPaymentSession}=fixture
      const {paymentCollection,paymentSession}=await createPaymentSession()
      const path="/store/payment-collections/"+paymentCollection.id+"/payment-sessions"
      await assert.rejects(api.post(path,{provider_id:"offline",offline:true},storeHeaders),e=>e.response?.status===409)
      await api.post("/admin/payments/"+paymentSession.id+"/capture",undefined,
        {headers:{...adminHeaders.headers,"Idempotency-Key":"capture-client-data"}})
      await assert.rejects(api.post(path+"/"+paymentSession.id,{client_data:{late:true}},storeHeaders),e=>e.response?.status===409)
    })
    regions(fixture)
  })
}
