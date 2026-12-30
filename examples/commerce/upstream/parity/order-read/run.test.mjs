import {describe,it} from "node:test"
import assert from "node:assert/strict"
import {orderCheckout} from "./checkout.mjs"
import {cases} from "./cases.mts"
import {directories} from "../../currency/currency-fixture.mjs"

// The paired runner shares these declarations with the order mutation suite.
// The standalone fixture needs exactly one placed order for the search cases.
for(const {api,name,adminHeaders,storeHeaders} of directories()){
  if(name!=="market") continue
  const checkout=await orderCheckout({api,adminHeaders,storeHeaders})
  const {detail,placed,shipping_address,billing_address,quoted,collection,shippingOption}=await checkout()
  const order=await detail()
  const getDetailTotal=async query=>(await detail(query)).total
  const getListTotal=async query=>(await api.get("/admin/orders?"+query,adminHeaders)).data.orders
    .find(row=>row.id===placed.id).total
  describe(name+" Admin order reads",()=>{
    cases({api,adminHeaders,order,seeder:{shippingOption},getDetailTotal,getListTotal})
    it("projects only requested address and payment fields and preserves the checkout amount",async()=>{
      const fields="id,total,shipping_address.city,billing_address.address_2,*sales_channel,"+
        "*payment_collections,*payment_collections.payment_sessions,*shipping_methods,+shipping_methods.tax_lines"
      const projected=await detail("fields="+encodeURIComponent(fields))
      assert.deepEqual(projected.shipping_address,{city:shipping_address.city})
      assert.deepEqual(projected.billing_address,{address_2:billing_address.address_2})
      assert.equal(projected.total,quoted.quote.total)
      assert.equal(order.summary.current_order_total,projected.total)
      assert.equal(order.summary.raw_current_order_total.value,String(projected.total))
      assert.equal(projected.sales_channel.id,"retail")
      assert.equal(projected.shipping_methods[0].amount,quoted.quote.shipping)
      assert.deepEqual(projected.shipping_methods[0].tax_lines,[])
      assert.equal(projected.shipping_methods[0].shipping_option,undefined)
      assert.equal(projected.payment_collections[0].id,collection.id)
      assert.equal(projected.payment_collections[0].amount,quoted.quote.total)
      assert.equal(projected.payment_collections[0].payments,undefined)
      const session=projected.payment_collections[0].payment_sessions[0]
      assert.equal(session.provider_id,"pp_system_default")
      assert.equal(session.data,undefined)
      assert.equal(projected.email,undefined)
      assert.equal(projected.items,undefined)
      for(const path of ["/admin/orders","/admin/orders/"+order.id]){
        await api.get(path+"?fields=payment_collections.payment_sessions.data",{
          ...adminHeaders,validateStatus:s=>s===400})
      }
    })
  })
}
