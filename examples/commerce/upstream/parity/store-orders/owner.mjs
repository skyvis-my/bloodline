import assert from "node:assert/strict"
import {describe,it} from "node:test"

// These local checks use the owning native subject. They do not count as upstream declarations.
export function ownerCases({api,adminHeaders,storeHeadersWithCustomer,customer,order,seeder}) {
  const path = () => "/store/orders/"+order.id
  describe("local native order owner checks",()=>{
    it("does not resolve other orders through field selection",async()=>{
      for (const fields of ["customer.orders.id","+customer.orders.*","customer.*,customer.orders.items.*"]) {
        const {data:{order:visible}} = await api.get(path(),
          {...storeHeadersWithCustomer,params:{fields}})
        assert.equal(visible.id,order.id)
        assert.equal(visible.customer?.orders,undefined)
      }
      await assert.rejects(api.get(path(),{headers:{Authorization:"Bearer bob"}}),
        error=>error.response?.status===404)
    })

    it("projects the order's linked customer, cart, items, and address",async()=>{
      const {data:{order:visible}} = await api.get(path(),{...storeHeadersWithCustomer,
        params:{fields:"+customer.email,+cart.id"}})
      assert.deepEqual(visible.customer,{id:customer.id,email:customer.email})
      assert.equal(typeof visible.cart?.id,"string")
      assert.ok(visible.items?.length)
      assert.ok(visible.shipping_address)
    })

    it("exposes fulfillment progress and keeps provider data private",async()=>{
      const {data:{order:adminOrder}} = await api.post("/admin/orders/"+order.id+"/fulfillments",{
        shipping_option_id:seeder.shippingOption.id,location_id:seeder.stockLocation.id,
        items:[{id:order.items[0].id,quantity:1}],
      },adminHeaders)
      const [adminFulfillment] = adminOrder.fulfillments
      assert.equal(adminFulfillment.provider_id,"manual_manual")
      assert.equal(adminFulfillment.shipping_option_id,seeder.shippingOption.id)

      const {data:{order:visible}} = await api.get(path(),storeHeadersWithCustomer)
      assert.equal(visible.fulfillment_status,"fulfilled")
      assert.equal(visible.fulfillments.length,1)
      const [fulfillment] = visible.fulfillments
      assert.equal(fulfillment.id,adminFulfillment.id)
      for (const privateField of ["data","metadata","provider_id"])
        assert.equal(Object.hasOwn(fulfillment,privateField),false)
    })
  })
}
