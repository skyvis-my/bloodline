import {it} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"

export function variantChecks({name,api,input,product,storeHeaders,adminHeaders}) {
  const id = size => product.variants.find(v=>v.title===size).id
  const items = [{variant_id:id("small"),quantity:2},{variant_id:id("large"),quantity:1}]
  const create = async lines=>(await api.post("/store/carts",{...input,items:lines},storeHeaders)).data.cart
  it("recalculates one size without changing its sibling",async()=>{
    const cart = await create(items)
    assert.equal(cart.items.length,2)
    assert.equal(cart.total,35)
    const line = cart.items.find(i=>i.variant_id===id("large"))
    const path = "/store/carts/"+cart.id+"/line-items/"+line.id
    const updated = (await api.post(path,{quantity:3},storeHeaders)).data.cart
    assert.equal(updated.total,65)
    const {data:{parent}} = await api.delete(path,storeHeaders)
    assert.equal(parent.total,20)
    assert.deepEqual(parent.items.map(i=>i.variant_id),[id("small")])
  })
  if (name!=="Market") return
  it("reserves aggregate stock once and restores the full quantity on cancellation",async()=>{
    const target = "/admin/products/"+product.id+"/stock"
    const stock = async ()=>(await api.get("/store/products/"+product.id,storeHeaders)).data.product.stock
    const add = async quantity=>api.post(target,{quantity},adminHeaders)
    const cart = await create([...items,{...items[1],metadata:{engraving:"Gift"}}])
    assert.equal(cart.items.length,3)
    assert.equal(cart.total,50)
    const path = "/store/carts/"+cart.id
    const quote = (await api.post(path+"/quote",
      {email:input.email,address:"1 Main St",country:"us",coupon:""},storeHeaders)).data.cart
    assert.equal(quote.quote.subtotal,5000)
    const complete = async ()=>api.post(path+"/complete",undefined,{headers:{
      ...storeHeaders.headers,"Idempotency-Key":randomUUID(),"If-Match":'"'+quote.version+'"'}})
    await add(3)
    await assert.rejects(complete(),e=>e.response?.status===409)
    assert.equal(await stock(),3)
    await add(1)
    await complete()
    assert.equal(await stock(),0)
    const {data:{order}} = await api.get("/store/orders/"+cart.id,storeHeaders)
    assert.equal(order.items.length,3)
    assert.equal(order.items.find(i=>i.metadata?.engraving==="Gift").variant_id,id("large"))
    const cancel = ()=>api.post("/admin/orders/"+cart.id+"/fulfillment",{status:"cancelled"},adminHeaders)
    await cancel()
    await assert.rejects(cancel(),e=>e.response?.status===409)
    assert.equal(await stock(),4)
  })
}
