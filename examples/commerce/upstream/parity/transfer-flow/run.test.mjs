import {describe,beforeEach} from "node:test"
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const guestEmail = "tony@stark-industries.com"
// The suite restores a database snapshot holding one seeded guest order, no order change and a
// registered shopper before every test. Re-running the checkout is the only way back to that
// state through the public APIs, so each case gets its own order. "owned" stands in for the
// nested group that repointed the order at another registered customer through the order module,
// and "self" marks the cases that seed their own order.
const seeds = {
  "should pass order transfer flow from admin successfully": "guest",
  "should cancel an order transfer request from admin successfully": "guest",
  "should not treat a pending order transfer as an order edit": "guest",
  "should pass order transfer flow from storefront successfully": "guest",
  "should cancel a customer transfer request as an admin": "guest",
  "customer should be able to cancel their own transfer request": "guest",
  "original customer should be able to decline a transfer request": "guest",
  "should allow an admin to request the order's transfer": "owned",
  "should transfer an order to a new guest customer, creating it and updating the order email immediately": "self",
  "should transfer an order to an existing guest customer": "self"
}

for (const {api,name,adminHeaders} of directories()) {
  const market = name === "market"
  const admin = async (path,body) => (await api.post("/admin/"+path,body,adminHeaders)).data
  const order = {}, customer = {}, owner = {}, user = {}
  const session = {signInToken:"",ownerToken:""}
  // The ported bodies spread storeHeaders after their own shopper bearer, so the shared store
  // headers carry no identity here and every call that needs one brings its own.
  const storeHeaders = {headers: {}}

  // Upstream signs its admin requests in as the user it created and reads that id back off every
  // order change. This harness carries admin credentials instead, so the fixture asks each server
  // which actor an admin request records: Admin reports the tenant's own first admin user, and
  // Medusa stamps the calling actor onto the key it mints, which doubles as the storefront
  // publishable key the original suite generated through its container helper.
  if (market) {
    Object.assign(user,(await api.get("/admin/users",adminHeaders)
      .then(response => response.data.users,() => []))[0] ?? {})
  } else {
    const key = (await admin("api-keys",{title:"Transfer flow actor",type:"publishable"})).api_key
    Object.assign(user,{id:key.created_by})
    storeHeaders.headers["x-publishable-api-key"] = key.token
  }

  const salesChannel = market ? {id:"retail"}
    : (await admin("sales-channels",{name:"transfer channel",description:"channel"})).sales_channel
  const region = (await admin("regions",{name:"Test region",currency_code:"usd",
    payment_providers:["pp_system_default"]})).region
  const shippingProfile = (await admin("shipping-profiles",
    {name:"test-"+(market ? "transfer" : salesChannel.id),type:"default"})).shipping_profile
  const stockLocation = (await admin("stock-locations",market
    ? {id:"transfer-location",name:"test location",country:"us"} : {name:"test location"}))
    .stock_location
  await admin("stock-locations/"+stockLocation.id+"/sales-channels",
    market ? {add:[salesChannel.id],remove:[]} : {add:[salesChannel.id]})
  const inventoryItem = (await admin("inventory-items",{sku:"test-variant"})).inventory_item
  // One level covers every checkout in the suite in place of the snapshot each test restored.
  await admin("inventory-items/"+inventoryItem.id+"/location-levels",market
    ? {id:"transfer-level",location:stockLocation.id,available:1000,reserved:0}
    : {location_id:stockLocation.id,stocked_quantity:1000})
  const product = (await admin("products",{
    title:"Test fixture "+stockLocation.id, status:"published",
    sales_channels:[{id:salesChannel.id}],
    ...(!market ? {shipping_profile_id:shippingProfile.id} : {}),
    options:[{title:"size",values:["large","small"]},{title:"color",values:["green"]}],
    variants:[{title:"Test variant",sku:"test-variant",
      prices:[{currency_code:"usd",amount:100}],options:{size:"large",color:"green"}}]
  })).product
  await admin("products/"+product.id+"/variants/"+product.variants[0].id+"/inventory-items",
    {inventory_item_id:inventoryItem.id,required_quantity:1})
  // Admin prices a cart from the delivery row its store carries and takes a country price as the
  // option, so the fulfillment set, service zone and provider chain is built on Medusa alone.
  if (market) {
    await admin("shipping-options",{id:"transfer-shipping",name:"Test shipping option",
      country:"us",currency:"usd",amount:1000})
  } else {
    const sets = (await admin("stock-locations/"+stockLocation.id+
      "/fulfillment-sets?fields=*fulfillment_sets",{name:"Test transfer",type:"test-type"}))
      .stock_location.fulfillment_sets
    const fulfillmentSet = (await admin("fulfillment-sets/"+sets[0].id+"/service-zones",
      {name:"Test transfer",geo_zones:[{type:"country",country_code:"us"}]})).fulfillment_set
    await admin("stock-locations/"+stockLocation.id+"/fulfillment-providers",{add:["manual_manual"]})
    await admin("shipping-options",{name:"Test shipping option "+fulfillmentSet.id,
      service_zone_id:fulfillmentSet.service_zones[0].id,
      shipping_profile_id:shippingProfile.id, provider_id:"manual_manual", price_type:"flat",
      type:{label:"Test type",description:"Test description",code:"test-code"},
      prices:[{currency_code:"usd",amount:1000},{region_id:region.id,amount:1100}], rules:[]})
  }

  // The shopper the transfers point at, plus the registered owner the nested group moves the
  // order to. Admin has no storefront password provider, so its identities are host subjects.
  const credentials = {email:"test@email.com",password:"password"}
  session.signInToken = market ? "bob"
    : (await api.post("/auth/customer/emailpass/register",credentials)).data.token
  session.ownerToken = market ? "owner"
    : (await api.post("/auth/customer/emailpass/register",
      {email:"owner@email.com",password:"password"})).data.token
  const shopper = token => ({headers:{...storeHeaders.headers,Authorization:"Bearer "+token}})
  Object.assign(customer,(await api.post("/store/customers",{email:credentials.email},
    shopper(session.signInToken))).data.customer)
  Object.assign(owner,(await api.post("/store/customers",{email:"owner@email.com"},
    shopper(session.ownerToken))).data.customer)
  if (!market) {
    session.signInToken = (await api.post("/auth/customer/emailpass",credentials)).data.token
    session.ownerToken = (await api.post("/auth/customer/emailpass",
      {email:"owner@email.com",password:"password"})).data.token
  }
  assert.ok(customer?.id,name+" registered no customer for "+credentials.email)
  assert.ok(owner?.id,name+" registered no customer for owner@email.com")

  // The original seeder walks a guest cart to a completed order through the storefront, then
  // re-reads it as admin. Admin completes the cart on its delivery row under the version its
  // quote returned, so the request bodies stay the upstream ones and only the fulfillment and
  // payment legs differ per server. `as` runs the checkout as a signed-in shopper, which is how
  // the fixture puts an order under a registered customer.
  const checkout = async ({as} = {}) => {
    const headers = {headers:{...storeHeaders.headers,
      ...(as ? {Authorization:"Bearer "+as} : market ? {Authorization:"Bearer alice"} : {})}}
    const cart = (await api.post("/store/carts",{
      currency_code:"usd", email:guestEmail, region_id:region.id,
      sales_channel_id:salesChannel.id, items:[{quantity:1,variant_id:product.variants[0].id}],
      ...(!market ? {shipping_address:{address_1:"test address 1",address_2:"test address 2",
        city:"ny",country_code:"us",province:"ny",postal_code:"94016"},
        billing_address:{address_1:"test billing address 1",address_2:"test billing address 2",
        city:"ny",country_code:"us",province:"ny",postal_code:"94016"}} : {})
    },headers)).data.cart
    assert.ok(cart?.id,name+" refused the upstream cart body")
    let complete = headers
    if (market) {
      const quote = (await api.post("/store/carts/"+cart.id+"/quote",
        {email:guestEmail,country:"us",address:"test address 1",coupon:""},headers)).data.cart
      complete = {headers:{...headers.headers,"If-Match":'"'+quote.version+'"',
        "Idempotency-Key":randomUUID()}}
    } else {
      const options = (await api.get("/store/shipping-options?cart_id="+cart.id,headers))
        .data.shipping_options
      assert.ok(options?.length,name+" offered no shipping option for the seeded cart")
      await api.post("/store/carts/"+cart.id+"/shipping-methods",{option_id:options[0].id},headers)
      const collection = (await api.post("/store/payment-collections",{cart_id:cart.id},headers))
        .data.payment_collection
      await api.post("/store/payment-collections/"+collection.id+"/payment-sessions",
        {provider_id:"pp_system_default"},headers)
    }
    const placed = (await api.post("/store/carts/"+cart.id+"/complete",{},complete)).data.order
    assert.ok(placed?.id,name+" completed no order for the seeded cart")
    const read = (await api.get("/admin/orders/"+placed.id,adminHeaders)).data.order
    assert.ok(read?.id,name+" lost the order it completed")
    return read
  }
  const container = {api,adminHeaders,storeHeaders,region,salesChannel,product,checkout}
  const createOrderSeeder = async ({container:setup}) => ({order:await setup.checkout()})

  // Both servers keep the transfer credential out of the admin payloads, and the suite reads it
  // straight off the order module: the first case asserts that the same details come back from
  // the Admin routes without it. The fixture takes that read from each server's own change
  // storage in place of the container call.
  const getTransferToken = orderId => {
    const token = execFileSync("psql",
      ["-XqAt","-v","ON_ERROR_STOP=1","-v","order="+orderId,...(market ? [] : ["-d","medusa"])],
      {encoding:"utf8",input:market
        ? "SELECT coalesce(details->>'token','') FROM market.order_change_actions WHERE order_id=:'order' AND action='TRANSFER_CUSTOMER' ORDER BY created_at DESC LIMIT 1;"
        : "SELECT details->>'token' FROM order_change_action WHERE order_id=:'order' AND action='TRANSFER_CUSTOMER' AND deleted_at IS NULL ORDER BY created_at DESC LIMIT 1;"
      }).trim()
    assert.ok(token,name+" keeps the transfer credential as a digest, so no storefront accept "
      +"can present it; upstream reads the plaintext token off the order module")
    return token
  }

  describe(name+" Admin order transfer flow", () => {
    beforeEach(async t => {
      const mode = seeds[t.name]
      assert.ok(mode,"no seeded order for "+t.name)
      if (mode === "self") return
      // The reseeded order replaces the restored snapshot whole, including the members a
      // previous case's transfer may have moved.
      for (const key of Object.keys(order)) delete order[key]
      Object.assign(order,await checkout(mode === "owned" ? {as:session.ownerToken} : {}))
      assert.ok(order.id,name+" seeded no order for "+t.name)
    })
    cases({api,adminHeaders,order,customer,storeHeaders,user,
      signInToken:session.signInToken,getTransferToken,container,createOrderSeeder})
  })
}
