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
// and "self" marks the cases that seed their own order. Admin has no module call and no snapshot,
// so its "owned" order is the same guest checkout with the shopper attached to the cart.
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
  // Market seeds no retail sales channel, but the suite addresses that fixed id throughout, so it
  // is minted here. Every order in this file shares one database, so a live row is expected.
  const mint = async (path,body) => (await api.post("/admin/"+path,body,
    {...adminHeaders,validateStatus:status=>status<300||status===409})).data
  if (market) await mint("sales-channels",{id:"retail",name:"Transfer retail",kind:"retail",currency:"usd"})
  const order = {}, customer = {}, owner = {}, user = {}
  const session = {signInToken:"",ownerToken:""}
  // The ported bodies spread storeHeaders after their own shopper bearer, so the shared store
  // headers carry no identity here and every call that needs one brings its own.
  const storeHeaders = {headers: {}}

  // Upstream signs its admin requests in as the user it created and reads that id back off every
  // order change. This harness carries admin credentials instead, so the fixture names the actor
  // each server records: Admin stamps the calling subject onto the change rows, and the storefront
  // auth map resolves the admin bearer to the demo tenant's "admin" subject. Medusa stamps the
  // calling actor onto the key it mints, which doubles as the storefront publishable key the
  // original suite generated through its container helper.
  if (market) {
    Object.assign(user,{id:"admin"})
  } else {
    const key = (await admin("api-keys",{title:"Transfer flow actor",type:"publishable"})).api_key
    Object.assign(user,{id:key.created_by})
    storeHeaders.headers["x-publishable-api-key"] = key.token
  }

  const tag = market ? randomUUID().slice(0,8) : ""
  const salesChannel = market ? {id:"retail"}
    : (await admin("sales-channels",{name:"transfer channel",description:"channel"})).sales_channel
  // Admin ships its demo region with a us country and the system payment provider attached, so the
  // market lane opens its carts there instead of in a region this fixture created.
  const region = market ? {id:"reg_us"}
    : (await admin("regions",{name:"Test region",currency_code:"usd",
      payment_providers:["pp_system_default"]})).region
  const shippingProfile = (await admin("shipping-profiles",
    {name:"test-"+(market ? tag : salesChannel.id),type:"default"})).shipping_profile
  const stockLocation = (await admin("stock-locations",market
    ? {name:"test location "+tag,address:{address_1:"1 Main St",country_code:"US"}}
    : {name:"test location"})).stock_location
  await admin("stock-locations/"+stockLocation.id+"/sales-channels",
    market ? {add:[salesChannel.id],remove:[]} : {add:[salesChannel.id]})
  const inventoryItem = (await admin("inventory-items",market
    ? {sku:"test-variant-"+tag} : {sku:"test-variant"})).inventory_item
  // One level covers every checkout in the suite in place of the snapshot each test restored.
  await admin("inventory-items/"+inventoryItem.id+"/location-levels",
    {location_id:stockLocation.id,stocked_quantity:1000})
  const product = (await admin("products",{
    title:"Test fixture "+stockLocation.id, status:"published",
    sales_channels:[{id:salesChannel.id}],
    // Admin reads the shipping profile and the stock link off the product create body, while the
    // reference server links them through the variant route the original spec used.
    ...(market ? {shipping_profile_id:shippingProfile.id} : {}),
    options:[{title:"size",values:["large","small"]},{title:"color",values:["green"]}],
    variants:[{title:"Test variant",sku:market ? "test-variant-"+tag : "test-variant",
      prices:[{currency_code:"usd",amount:100}],options:{size:"large",color:"green"},
      ...(market ? {inventory_items:[{inventory_item_id:inventoryItem.id,required_quantity:1}]} : {})}]
  })).product
  assert.ok(product.variants?.[0]?.id,name+" seeded no variant to sell")
  if (!market) {
    await admin("products/"+product.id+"/variants/"+product.variants[0].id+"/inventory-items",
      {inventory_item_id:inventoryItem.id,required_quantity:1})
  }
  // Admin prices a cart from the delivery row its store carries and takes a country price as the
  // option, so the fulfillment set, service zone and provider chain is built on both servers.
  let quoteOption
  if (market) {
    await admin("stock-locations/"+stockLocation.id+"/fulfillment-providers",{add:["manual_manual"]})
    const sets = (await admin("stock-locations/"+stockLocation.id+
      "/fulfillment-sets?fields=id,*fulfillment_sets",{name:"Test transfer "+tag,type:"shipping"}))
      .stock_location.fulfillment_sets
    const zone = "transfer-zone-"+tag
    await admin("fulfillment-sets/"+sets[0].id+"/service-zones",{id:zone,name:"Test transfer",
      country:"us"})
    quoteOption = (await admin("shipping-options",{name:"Test shipping option "+zone,
      service_zone_id:zone,shipping_profile_id:shippingProfile.id,provider_id:"manual_manual",
      price_type:"flat",type:{label:"Test type",description:"Test description",code:"test-code"},
      prices:[{currency_code:"usd",amount:1000}]})).shipping_option
    assert.ok(quoteOption?.id,name+" seeded no quotable shipping option")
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
  // order to. Admin has no storefront password provider, so its identities are host subjects:
  // `newbie`, which the seed leaves without an account so the pinned test@email.com lands on it
  // (the seeded `bob` is bob@example.test and would answer every new_email assertion), and
  // `alice`, whose seeded account owns the order the nested group transfers.
  const credentials = {email:"test@email.com",password:"password"}
  session.signInToken = market ? "newbie"
    : (await api.post("/auth/customer/emailpass/register",credentials)).data.token
  session.ownerToken = market ? "alice"
    : (await api.post("/auth/customer/emailpass/register",
      {email:"owner@email.com",password:"password"})).data.token
  const shopper = token => ({headers:{...storeHeaders.headers,Authorization:"Bearer "+token}})
  Object.assign(customer,(await api.post("/store/customers",{email:credentials.email},
    shopper(session.signInToken))).data.customer)
  Object.assign(owner,market ? (await api.get("/store/customers/me",shopper(session.ownerToken))).data.customer
    : (await api.post("/store/customers",{email:"owner@email.com"},
      shopper(session.ownerToken))).data.customer)
  if (!market) {
    session.signInToken = (await api.post("/auth/customer/emailpass",credentials)).data.token
    session.ownerToken = (await api.post("/auth/customer/emailpass",
      {email:"owner@email.com",password:"password"})).data.token
  }
  assert.ok(customer?.id,name+" registered no customer for "+credentials.email)
  assert.ok(owner?.id,name+" found no owner account for "+(market ? session.ownerToken : "owner@email.com"))

  // The original seeder walks a guest cart to a completed order through the storefront, then
  // re-reads it as admin. Admin opens and prices the cart on its own delivery row, so the pinned
  // upstream body reaches the reference server and the native cart body carries only the fields
  // shop.cart_create accepts; both servers settle the same system payment session. `as` runs the
  // checkout as a signed-in shopper, which is how the fixture puts an order under a registered
  // customer, and `attach` is Admin's link call for that customer.
  const checkout = async ({as,attach} = {}) => {
    const headers = {headers:{...storeHeaders.headers,
      ...(as ? {Authorization:"Bearer "+as} : market ? {Authorization:"Bearer alice"} : {})}}
    const shipping_address = {address_1:"test address 1",address_2:"test address 2",
      city:"ny",country_code:"us",province:"ny",postal_code:"94016"}
    const billing_address = {address_1:"test billing address 1",address_2:"test billing address 2",
      city:"ny",country_code:"us",province:"ny",postal_code:"94016"}
    const items = [{quantity:1,variant_id:product.variants[0].id}]
    // Admin refuses a channel selector until a storefront key scopes the channels, so its cart
    // opens in the region alone and takes its currency from there.
    const cart = (await api.post("/store/carts",market
      ? {region_id:region.id,email:guestEmail,items,shipping_address,billing_address}
      : {currency_code:"usd",email:guestEmail,region_id:region.id,items,shipping_address,
        billing_address,sales_channel_id:salesChannel.id},headers)).data.cart
    assert.ok(cart?.id,name+" refused the seeded cart body")
    if (market && attach) {
      await api.post("/store/carts/"+cart.id+"/customer",{},headers)
    }
    let complete = headers
    if (market) {
      const quote = (await api.post("/store/carts/"+cart.id+"/quote",
        {email:guestEmail,country:"us",province:"ny",address:"test address 1",coupon:"",
          option_id:quoteOption.id},headers)).data.cart
      assert.ok(quote?.quote,name+" priced no quote for the seeded cart")
      complete = {headers:{...headers.headers,"If-Match":'"'+quote.version+'"',
        "Idempotency-Key":randomUUID(),Prefer:"return=representation"}}
    } else {
      const options = (await api.get("/store/shipping-options?cart_id="+cart.id,headers))
        .data.shipping_options
      assert.ok(options?.length,name+" offered no shipping option for the seeded cart")
      await api.post("/store/carts/"+cart.id+"/shipping-methods",{option_id:options[0].id},headers)
    }
    const collection = (await api.post("/store/payment-collections",{cart_id:cart.id},headers))
      .data.payment_collection
    await api.post("/store/payment-collections/"+collection.id+"/payment-sessions",
      {provider_id:"pp_system_default"},headers)
    const placed = (await api.post("/store/carts/"+cart.id+"/complete",{},complete)).data.order
    assert.ok(placed?.id,name+" completed no order for the seeded cart")
    const read = (await api.get("/admin/orders/"+placed.id,adminHeaders)).data.order
    assert.ok(read?.id,name+" lost the order it completed")
    return read
  }
  const container = {api,adminHeaders,storeHeaders,region,salesChannel,product,checkout}
  const createOrderSeeder = async ({container:setup}) => ({order:await setup.checkout()})

  // Both servers keep the transfer credential out of the admin payloads, and the suite reads it
  // straight off the order module: the first case asserts that the same details come back from the
  // Admin routes without it. The fixture takes that read from each server's own storage in place of
  // the container call. Admin keeps only the digest on the order and hands the plaintext to the
  // original guest's email delivery, so the fixture reads that delivery through the same restricted
  // mailbox role the native account suites use: one grant on one view, no superuser read.
  const mailbox = "transfer_fixture"
  const getTransferToken = orderId => {
    if (market) assert.ok(process.env.TRANSFER_FIXTURE_PASSWORD,
      name+" has no "+mailbox+" mailbox password; run.sh must create the role and grant it the view")
    const token = execFileSync("psql",market
      ? ["-XqAt","-U",mailbox,"-v","ON_ERROR_STOP=1","-v","order="+orderId]
      : ["-XqAt","-d","medusa","-v","ON_ERROR_STOP=1","-v","order="+orderId],
      {encoding:"utf8",
        ...(market ? {env:{...process.env,PGPASSWORD:process.env.TRANSFER_FIXTURE_PASSWORD}} : {}),
        input:market
          ? "SELECT token FROM public.transfer_test_mail WHERE order_id=:'order';"
          : "SELECT details->>'token' FROM order_change_action WHERE order_id=:'order' AND action='TRANSFER_CUSTOMER' AND deleted_at IS NULL ORDER BY created_at DESC LIMIT 1;"
      }).trim()
    assert.ok(market ? /^[0-9a-f]{64}$/.test(token) : token,
      name+" recorded no guest transfer credential for "+orderId
      +(market ? " in "+mailbox+"'s test mailbox; Admin queues it on the guest request only"
        : "; upstream reads the plaintext token off the order module"))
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
      Object.assign(order,await checkout(mode === "owned" ? {as:session.ownerToken,attach:true} : {}))
      assert.ok(order.id,name+" seeded no order for "+t.name)
    })
    cases({api,adminHeaders,order,customer,storeHeaders,user,
      signInToken:session.signInToken,getTransferToken,container,createOrderSeeder})
  })
}
