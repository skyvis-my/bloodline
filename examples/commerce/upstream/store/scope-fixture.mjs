import {describe,beforeEach,it} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {cases as errors} from "../visibility/channel-errors.mjs"
import {cases as products} from "../catalog/product-scope.mjs"
import {cases as carts} from "../cart/cart-scope.mjs"

export function scopeChecks({name,api,adminHeaders,salesChannel1,salesChannel2,product1,product2,region,key,post}) {
  const market = name==="Market"
  const headers = pk=>({headers:{"x-publishable-api-key":pk.token}})
  const attach = (pk,add)=>post("api-keys/"+pk.id+"/sales-channels",{add})
  describe(name+" product channel scope",()=>{
    const publishableKey={}
    beforeEach(async()=>Object.assign(publishableKey,await key("Product scope")))
    products({api,adminHeaders,publishableKey,salesChannel1,salesChannel2,product1,product2})
    if (market) it("keeps channel filtering on search and clears it on pooled reuse",async()=>{
      await attach(publishableKey,[salesChannel1.id])
      const rows=async config=>(await api.get("/store/products?q=Variant",config)).data.products.map(p=>p.id)
      assert.deepEqual(await rows(headers(publishableKey)),[product1.id])
      assert.ok(!(await rows({})).includes(product1.id))
    })
  })
  describe(name+" channel errors",()=>{
    const publishableKey1={}
    beforeEach(async()=>{
      Object.assign(publishableKey1,await key("Channel errors"))
      await attach(publishableKey1,[salesChannel1.id])
    })
    errors({api,publishableKey1,salesChannel2})
  })
  describe(name+" cart channel scope",()=>{
    const cart={}, scopedStoreHeaders={}, pk={}
    const input={region_id:region.id,sales_channel_id:salesChannel1.id}
    beforeEach(async()=>{
      Object.assign(pk,await key("Cart scope"))
      await attach(pk,[salesChannel1.id])
      Object.assign(scopedStoreHeaders,headers(pk))
      Object.assign(cart,(await api.post("/store/carts",input,scopedStoreHeaders)).data.cart)
    })
    carts({api,cart,salesChannel:salesChannel1,otherSalesChannel:salesChannel2,scopedStoreHeaders})
    if (!market) return
    it("binds retained cart creation responses to the original live key",async()=>{
      const requestKey=randomUUID()
      const create=selector=>api.post("/store/carts",input,{headers:{
        ...headers(selector).headers,Prefer:"return=representation","Idempotency-Key":requestKey}})
      const original=await create(pk)
      const replay=await create(pk)
      assert.equal(replay.headers["idempotent-replay"],"true")
      assert.deepEqual(replay.data,original.data)
      const other=await key("Alternate scope")
      await attach(other,[salesChannel1.id])
      await assert.rejects(create(other),e=>e.response?.status===409)
      await post("api-keys/"+pk.id+"/revoke",{})
      await assert.rejects(create(pk),e=>e.response?.status===403)
    })
    it("requires the same active key even for another key on the same channel",async()=>{
      const other=await key("Other storefront")
      await attach(other,[salesChannel1.id])
      const path="/store/carts/"+cart.id
      for(const cfg of [{},headers(other)]) {
        await assert.rejects(api.get(path,cfg),e=>e.response?.status===404)
        await assert.rejects(api.post(path+"/line-items",{variant_id:product1.variants[0].id,quantity:1},cfg),e=>e.response?.status===404)
      }
      await post("api-keys/"+pk.id+"/revoke",{})
      await assert.rejects(api.get(path,scopedStoreHeaders),e=>e.response?.status===403)
    })
    it("replays a bodyless scoped promotion removal",async()=>{
      const created=(await api.post("/store/carts",{...input,items:[
        {variant_id:product1.variants[0].id,quantity:1}]},scopedStoreHeaders)).data.cart
      const path="/store/carts/"+created.id
      await api.post(path+"/quote",{email:"buyer@example.test",address:"1 Main St",country:"us",coupon:""},scopedStoreHeaders)
      const config={headers:{...scopedStoreHeaders.headers,"Idempotency-Key":randomUUID()}}
      const cleared=await api.delete(path+"/promotions",config)
      const replay=await api.delete(path+"/promotions",config)
      assert.equal(replay.data.decision,"replayed")
      assert.equal(replay.headers["idempotent-replayed"],"true")
      assert.equal((await api.get(path,scopedStoreHeaders)).data.cart.version,cleared.data.cart.version)
    })
    it("infers the only channel and checks membership again at checkout",async()=>{
      const created=(await api.post("/store/carts",{region_id:region.id,items:[
        {variant_id:product1.variants[0].id,quantity:1}]},scopedStoreHeaders)).data.cart
      assert.equal(created.sales_channel_id,salesChannel1.id)
      const path="/store/carts/"+created.id
      const {data}=await api.post(path+"/quote",{email:"buyer@example.test",address:"1 Main St",country:"us",coupon:""},scopedStoreHeaders)
      const config={headers:{...scopedStoreHeaders.headers,"If-Match":'"'+data.cart.version+'"',"Idempotency-Key":randomUUID()}}
      await post("api-keys/"+pk.id+"/sales-channels",{add:[],remove:[salesChannel1.id]})
      await assert.rejects(api.post(path+"/complete",{},config),e=>e.response?.status===404)
      await attach(pk,[salesChannel1.id])
      assert.ok((await api.post(path+"/complete",{},config)).data.order.id)
      const status=path+"/complete/status"
      assert.equal((await api.get(status,config)).data.decision,"confirmed")
      const alternate=await key("Checkout status alternate")
      await attach(alternate,[salesChannel1.id])
      await assert.rejects(api.get(status,{headers:{...config.headers,...headers(alternate).headers}}),
        e=>e.response?.status===404)
    })
  })
}
