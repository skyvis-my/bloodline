import {describe,before,it} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const address = {first_name:"Tony",last_name:"Stark",address_1:"1 Main Street",
  city:"Brooklyn",province:"NY",postal_code:"11201",country_code:"us"}

// The three pinned bodies read GET /store/orders/:id through storeHeaders. Upstream leaves that route
// open to a caller with no session, which is the disclosure this lane closes: admin/operations.blood:982
// files the route as .Authenticated and native/sql/33_orderread.sql:160 answers only for the subject the
// order was cut from. storeHeaders therefore carries the owning shopper. No assertion is relaxed by that
// rebinding: the pivot guard still has to hide the shopper's other orders from a caller who is allowed to
// read this one, the projection still has to resolve the order's own customer and cart, and the
// fulfillment still has to arrive without provider data.
//
// Market only, the way the sibling order-* suites are: directories()[1] is the reference Medusa server,
// which carries no store headers of its own, and the reference behaviour of these declarations is already
// recorded upstream. Alice is the shared default store identity here; bob and newbie are held by suites
// that assert an exact order-history length.
for (const {api,name,adminHeaders,storeHeaders} of directories()) {
  if (name !== "market") continue
  const order = {}, customer = {}, seeder = {}
  const admin = async (path, body) => (await api.post("/admin/"+path, body, adminHeaders)).data

  async function setup() {
    const tag = randomUUID()
    Object.assign(customer,(await api.get("/store/customers/me",storeHeaders)).data.customer)
    assert.ok(customer.email,"the store session carries no customer record")
    const {stock_location:location} = await admin("stock-locations",{name:"Owner depot "+tag,
      address:{address_1:"1 Owner Street",country_code:"US"}})
    await admin("stock-locations/"+location.id+"/fulfillment-providers",{add:["manual_manual"]})
    const {shipping_profile:profile} = await admin("shipping-profiles",{name:"Owner parcel "+tag,type:"default"})
    const {stock_location:linked} = await admin("stock-locations/"+location.id+
      "/fulfillment-sets?fields=*fulfillment_sets",{name:"Owner parcel "+tag,type:"shipping"})
    const zoneId = "order-store-owner-"+tag
    await admin("fulfillment-sets/"+linked.fulfillment_sets[0].id+"/service-zones",
      {id:zoneId,name:"Owner coverage "+tag,country:"us"})
    const {shipping_option:shippingOption} = await admin("shipping-options",{
      name:"Owner shipping "+tag,service_zone_id:zoneId,shipping_profile_id:profile.id,
      provider_id:"manual_manual",price_type:"flat",
      type:{label:"Ground",description:"Ground shipping",code:"owner-"+tag.slice(0,8)},
      prices:[{currency_code:"usd",amount:300}],
    })
    const {inventory_item:inventory} = await admin("inventory-items",{sku:"owner-"+tag})
    await admin("inventory-items/"+inventory.id+"/location-levels",{location_id:location.id,stocked_quantity:9})
    const {product} = await admin("products",{
      title:"Owner fixture "+tag,status:"published",shipping_profile_id:profile.id,
      options:[{title:"Size",values:["S"]}],variants:[{title:"Small",sku:"owner-"+tag,
        options:{Size:"S"},prices:[{currency_code:"usd",amount:1000}],
        inventory_items:[{inventory_item_id:inventory.id,required_quantity:1}]}],
    })
    Object.assign(seeder,{stockLocation:location,shippingOption})

    async function place() {
      const {data:{cart}} = await api.post("/store/carts",{region_id:"reg_us",email:customer.email,
        items:[{variant_id:product.variants[0].id,quantity:1}],
        shipping_address:address,billing_address:address},storeHeaders)
      const cartPath = "/store/carts/"+cart.id
      // The attach is what files the subject the store detail route later scopes the order to.
      await api.post(cartPath+"/customer",{},storeHeaders)
      const {data:{cart:quoted}} = await api.post(cartPath+"/quote",{email:customer.email,
        address:address.address_1,country:"us",province:"ny",coupon:"",option_id:shippingOption.id},storeHeaders)
      const {data:{payment_collection:payment}} = await api.post("/store/payment-collections",
        {cart_id:cart.id},storeHeaders)
      await api.post("/store/payment-collections/"+payment.id+"/payment-sessions",
        {provider_id:"pp_system_default"},storeHeaders)
      const {data:{order:placed}} = (await api.post(cartPath+"/complete",{},{headers:{...storeHeaders.headers,
        "Idempotency-Key":randomUUID(),"If-Match":'"'+quoted.version+'"',Prefer:"return=representation"}})).data
      assert.ok(placed?.id,"the fixture order never completed")
      return placed.id
    }

    Object.assign(order,(await api.get("/admin/orders/"+await place(),adminHeaders)).data.order)
    assert.ok(order.items?.[0]?.id,"fixture order omitted its line item ID")
    // A second order for the same shopper is what makes the pinned pivot guard discriminate: with one
    // order there is nothing in customer.orders to leak, so the assertion would pass for the wrong reason.
    await place()
    const {data: {orders: history}} = await api.get("/store/orders",storeHeaders)
    assert.ok(history.length >= 2,"the pivot guard needs two orders for one shopper")
  }

  describe(name+" Store order owner reads",()=>{
    before(setup)
    cases({api,adminHeaders,storeHeaders,order,customer,seeder})

    it("scopes the detail route to the order's own subject and tenant",async()=>{
      const path = "/store/orders/"+order.id
      const anonymous = await api.get(path,{headers:{},validateStatus:status=>status!==200})
      assert.equal(anonymous.status,403,"an unauthenticated caller read an order document")
      assert.equal(anonymous.data.order,undefined,"the refusal still carried an order document")
      // A known shopper in the tenant and a caller in another tenant both read the not-found refusal,
      // so this route cannot be used to tell an existing order from a missing one.
      for (const token of ["Bearer bob","Bearer other","Bearer second-admin"]) {
        const stranger = await api.get(path,{headers:{Authorization:token},
          validateStatus:status=>status!==200})
        assert.equal(stranger.status,404,token+" read an order that is not theirs")
        assert.equal(stranger.data.order,undefined)
      }
      const {data: {order: owned}} = await api.get(path,storeHeaders)
      assert.equal(owned.id,order.id)
      assert.equal(owned.subject,undefined,"the internal subject must not reach the wire")
      assert.equal(owned.metadata,undefined,"stored order metadata must not reach the wire")
    })
  })
}
