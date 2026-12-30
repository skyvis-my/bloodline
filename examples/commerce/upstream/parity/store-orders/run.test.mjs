import {describe,before} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {readFileSync} from "node:fs"
import {cases} from "./cases.mjs"
import {ownerCases} from "./owner.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const address = {first_name:"Tony",last_name:"Stark",address_1:"1 Main Street",
  city:"Brooklyn",province:"NY",postal_code:"11201",country_code:"us"}

for (const {api,name,adminHeaders,storeHeaders:directoryHeaders} of directories()) {
  const native = name === "market"
  const publicHeaders = native ? {headers:{}} : directoryHeaders
  const storeHeadersWithCustomer = {headers:{...publicHeaders.headers}}
  const order = {}, customer = {}, seeder = {}
  const admin = async (path, body) => (await api.post("/admin/"+path, body, adminHeaders)).data

  async function prepareCustomer(email) {
    if (native) {
      // Reserve the host's registration-test subject. Other native fixtures place orders as Alice or Bob.
      storeHeadersWithCustomer.headers.Authorization = "Bearer newbie"
      const current = await api.get("/store/customers/me",{...storeHeadersWithCustomer,
        validateStatus:status=>status===200||status===404})
      if (current.status === 404) {
        await api.post("/store/customers",{email,first_name:"Tony",last_name:"Stark"},
          {...storeHeadersWithCustomer,validateStatus:status=>status===200||status===409})
      }
      return (await api.get("/store/customers/me",storeHeadersWithCustomer)).data.customer
    }
    const credentials = {email,password:randomUUID()}
    const url = "/auth/customer/emailpass"
    const signup = (await api.post(url+"/register",credentials)).data
    const registered = (await api.post("/store/customers",{email,first_name:"Tony",last_name:"Stark"},
      {headers:{...publicHeaders.headers,Authorization:"Bearer "+signup.token}})).data.customer
    const session = (await api.post(url,credentials)).data
    storeHeadersWithCustomer.headers.Authorization = "Bearer "+session.token
    return registered
  }

  async function setup() {
    const tag = randomUUID()
    Object.assign(customer,await prepareCustomer("store-orders-"+tag+"@example.test"))
    const shared = native ? null : JSON.parse(readFileSync(process.env.FIXTURE))
    const regionId = native ? "reg_us" : shared.region
    const channel = native ? {} : {sales_channel_id:shared.retail}
    const {stock_location:location} = await admin("stock-locations",{name:"Order depot "+tag})
    if (!native) await admin("stock-locations/"+location.id+"/sales-channels",{add:[shared.retail]})
    await admin("stock-locations/"+location.id+"/fulfillment-providers",{add:["manual_manual"]})
    const {shipping_profile:profile} = await admin("shipping-profiles",{name:"Store orders "+tag,type:"default"})
    const {stock_location:updated} = await admin("stock-locations/"+location.id+
      "/fulfillment-sets?fields=*fulfillment_sets",{name:"Store orders "+tag,type:"shipping"})
    const setId = updated.fulfillment_sets[0].id
    const zoneId = "store-orders-"+tag
    const zone = await admin("fulfillment-sets/"+setId+"/service-zones",native
      ? {id:zoneId,name:"Order coverage "+tag,country:"us"}
      : {name:"Order coverage "+tag,geo_zones:[{type:"country",country_code:"us"}]})
    const {shipping_option:shippingOption} = await admin("shipping-options",{
      name:"Order shipping "+tag,service_zone_id:native?zoneId:zone.fulfillment_set.service_zones[0].id,
      shipping_profile_id:profile.id,provider_id:"manual_manual",price_type:"flat",
      type:{label:"Ground",description:"Ground shipping",code:"store-order-"+tag.slice(0,8)},
      prices:[{currency_code:"usd",amount:native?300:3}],
    })
    const {inventory_item:inventory} = await admin("inventory-items",{sku:"store-order-"+tag})
    await admin("inventory-items/"+inventory.id+"/location-levels",{location_id:location.id,stocked_quantity:5})
    const {product} = await admin("products",{
      title:"Order fixture "+tag,status:"published",shipping_profile_id:profile.id,
      ...(!native ? {sales_channels:[{id:shared.retail}]} : {}),
      options:[{title:"Size",values:["S"]}],variants:[{title:"Small",sku:"store-order-"+tag,
        options:{Size:"S"},prices:[{currency_code:"usd",amount:native?1000:10}],
        inventory_items:[{inventory_item_id:inventory.id,required_quantity:1}]}],
    })
    const items = [{variant_id:product.variants[0].id,quantity:1}]
    const {data:{cart}} = await api.post("/store/carts",{region_id:regionId,...channel,
      email:customer.email,items,shipping_address:address,billing_address:address},storeHeadersWithCustomer)
    const cartPath = "/store/carts/"+cart.id
    let completeHeaders = storeHeadersWithCustomer
    if (native) {
      await api.post(cartPath+"/customer",{},storeHeadersWithCustomer)
      const {data:{cart:quoted}} = await api.post(cartPath+"/quote",{email:customer.email,
        address:address.address_1,country:"us",province:"ny",coupon:"",option_id:shippingOption.id},
        storeHeadersWithCustomer)
      completeHeaders = {headers:{...storeHeadersWithCustomer.headers, "Idempotency-Key":randomUUID(),
        "If-Match":'"'+quoted.version+'"',Prefer:"return=representation"}}
    } else {
      await api.post(cartPath+"/shipping-methods",{option_id:shippingOption.id},storeHeadersWithCustomer)
    }
    const {data:{payment_collection:payment}} = await api.post("/store/payment-collections",
      {cart_id:cart.id},storeHeadersWithCustomer)
    await api.post("/store/payment-collections/"+payment.id+"/payment-sessions",
      {provider_id:"pp_system_default"},storeHeadersWithCustomer)
    const completed = (await api.post(cartPath+"/complete",{},completeHeaders)).data.order
    Object.assign(order,(await api.get("/admin/orders/"+completed.id,adminHeaders)).data.order)
    Object.assign(seeder,{stockLocation:location,shippingOption})
    assert.ok(order.items?.[0]?.id,"fixture order omitted its line item ID")

    // A draft for the same shopper makes the non-draft list assertion discriminate between the two.
    const {draft_order:draft} = await admin("draft-orders",{region_id:regionId,...channel,
      customer_id:customer.id,email:customer.email,items,shipping_address:address})
    assert.ok(draft?.id)
    if (native) {
      const hidden = await api.get("/store/orders/"+draft.id,
        {...storeHeadersWithCustomer,validateStatus:status=>status===404})
      assert.equal(hidden.status,404)
    }
  }

  describe(name+" Store orders",()=>{
    before(setup)
    cases({api,storeHeaders:publicHeaders,storeHeadersWithCustomer,order})
    if (native) ownerCases({api,adminHeaders,storeHeadersWithCustomer,customer,order,seeder})
  })
}
