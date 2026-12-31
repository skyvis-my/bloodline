import {describe,beforeEach,after} from "node:test"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const ClaimType = {REPLACE: "replace"}

for (const {api,name,adminHeaders} of directories()) {
  const market=name==="market"
  // The native subject ships no storefront key and no delivery tariff for the carts this suite
  // completes, so that lane files them itself under ids it owns, the way parity/order-read/
  // checkout.mjs does. Paired runs already carry them from the parity seed.
  const native=process.env.COMMERCE_SUBJECT==="native"
  const freight="payment-parity-freight"
  const order={}
  const adminUser={}
  const storeHeaders={headers:market?{Authorization:"Bearer alice"}:{}}
  const admin=async(path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data
  const mint=async(path,body)=>(await api.post("/admin/"+path,body,
    {...adminHeaders,validateStatus:status=>status<300||status===409})).data

  // Market requires a replay key on POST /admin/payments/:id/capture (admin/operations.blood:575)
  // and takes only {amount,reason} on refund (native/sql/42_refund.sql:30-33), so the key moves to
  // the header and the refund reason is renamed. The capture request body is left exactly as the
  // case sent it, so its amount survives; no assertion or idempotency key is altered.
  const guarded=market?api.interceptors.request.use(config=>{
    const write=config.url?.match(/^\/admin\/payments\/[^/]+\/(capture|refund)(?:\?|$)/)
    if (write) {
      const body=typeof config.data==="string"?JSON.parse(config.data):config.data??{}
      config.headers["Idempotency-Key"]=body.idempotency_key??randomUUID()
      if (write[1]==="refund") config.data={amount:body.amount,reason:body.note??body.refund_reason_id??"Payment parity refund"}
    }
    return config
  }):undefined

  // The original suite authenticates as the admin it created and reads that id off every
  // capture. This harness authenticates with a secret api key, so the author is the tenant's
  // own first admin user, which is the identity the servers record for an admin request.
  Object.assign(adminUser,(await api.get("/admin/users",adminHeaders)
    .then(response=>response.data.users,()=>[]))[0]??{})

  const salesChannel=market?{id:"retail"}
    :(await admin("sales-channels",{name:"payment channel",description:"channel"})).sales_channel
  // Only the seeded reg_us covers the "us" destination the quote is priced against and ships linked
  // to pp_system_default (native/sql/63_regions.sql:1-16); a fresh Admin region cannot claim that
  // country (native/settings/region-admin.test.mjs:26-28), so the native lane stays on it.
  const region=native?{id:"reg_us"}:(await admin("regions",market
    ?{name:"Test region",currency_code:"usd"}
    :{name:"Test region",currency_code:"usd",payment_providers:["pp_system_default"]})).region
  if (market&&!native) await admin("regions/"+region.id,{payment_providers:["pp_system_default"]})
  if (market) {
    await api.post("/admin/sales-channels",{id:"retail",name:"Payment retail",kind:"retail",currency:"usd"},
      {...adminHeaders,validateStatus:s=>s<300||s===409})
  }
  if (native) {
    // shop.cart_create refuses a cart that names a sales channel for a caller carrying no storefront
    // key (native/sql/20_cart.sql:204-213), and the quote prices the delivery leg from the selected
    // option instead of the standing 300 tariff (native/sql/67_delivery.sql:243-261), so the cases
    // only reach their authorized 100 once both are filed.
    const {api_key:key}=await mint("api-keys",{title:"Payment parity",type:"publishable"})
    if (key?.id) {
      await mint("api-keys/"+key.id+"/sales-channels",{add:[salesChannel.id]})
      storeHeaders.headers["x-publishable-api-key"]=key.id
    }
    await mint("shipping-options",{id:freight,name:"Payment freight",country:"us",currency:"usd",amount:0})
  }
  if (market) {
    const prefs=(await api.get("/admin/price-preferences",adminHeaders)).data.price_preferences
    const usd=prefs.find(p=>p.attribute==="currency_code"&&p.value==="usd")
    if (usd) await admin("price-preferences/"+usd.id,{is_tax_inclusive:true})
    else await admin("price-preferences",{attribute:"currency_code",value:"usd",is_tax_inclusive:true})
  } else {
    const {api_key}=await admin("api-keys",{title:"Payment parity",type:"publishable"})
    storeHeaders.headers["x-publishable-api-key"]=api_key.token
    await admin("api-keys/"+api_key.id+"/sales-channels",{add:[salesChannel.id]})
  }
  const stockLocation=(await admin("stock-locations",market
    ?{name:"test location",address:{address_1:"1 Main St",country_code:"us"}}
    :{name:"test location"})).stock_location
  await admin("stock-locations/"+stockLocation.id+"/sales-channels",{add:[salesChannel.id],remove:[]})
  const inventoryItem=(await admin("inventory-items",market
    ?{sku:"test-variant"}
    :{sku:"test-variant",requires_shipping:false})).inventory_item
  await admin("inventory-items/"+inventoryItem.id+"/location-levels",market
    ?{id:"payment-parity-"+stockLocation.id,location:stockLocation.id,available:1000,reserved:0}
    :{location_id:stockLocation.id,stocked_quantity:1000})
  const product=(await admin("products",{
    title:`Test fixture ${stockLocation.id}`,status:"published",
    sales_channels:[{id:salesChannel.id}],
    options:[{title:"size",values:["large","small"]},{title:"color",values:["green"]}],
    variants:[{title:"Test variant",sku:"test-variant",
      inventory_items:[{inventory_item_id:inventoryItem.id,required_quantity:1}],
      prices:[{currency_code:"usd",amount:100}],options:{size:"large",color:"green"}}]
  })).product
  const sets=(await api.post("/admin/stock-locations/"+stockLocation.id+
    "/fulfillment-sets?fields="+(market?"id,*fulfillment_sets":"*fulfillment_sets"),
    {name:"Test payment",type:market?"shipping":"payment-type"},adminHeaders))
    .data.stock_location.fulfillment_sets
  await admin("fulfillment-sets/"+sets[0].id+"/service-zones",
    market?{id:"payment-parity-zone",name:"Test payment",country:"us"}
      :{name:"Test payment",geo_zones:[{type:"country",country_code:"us"}]})
  await admin("stock-locations/"+stockLocation.id+"/fulfillment-providers",{add:["manual_manual"]})

  // The suite restores the database before each test, so every case starts from the same
  // fulfilled order holding one authorized payment of 100. Re-running the checkout is the
  // only way to reach that state again once a capture or a refund has moved the money.
  const restore=async()=>{
    const cart=(await api.post("/store/carts",{
      currency_code:"usd",email:"tony@stark-industries.com",region_id:region.id,
      sales_channel_id:salesChannel.id,items:[{quantity:1,variant_id:product.variants[0].id}],
      ...(market&&!native?{}:{
        shipping_address:{address_1:"test address 1",address_2:"test address 2",city:"ny",
          country_code:"us",province:"ny",postal_code:"94016"},
        billing_address:{address_1:"test billing address 1",address_2:"test billing address 2",
          city:"ny",country_code:"us",province:"ny",postal_code:"94016"},
      })
    },storeHeaders)).data.cart
    let version
    if (market) {
      const {data}=await api.post("/store/carts/"+cart.id+"/quote",native
        ?{country:"us",province:"ny",address:"1 Main St",email:"tony@stark-industries.com",
          coupon:"",option_id:freight}
        :{country:"us",address:"1 Main St",email:"tony@stark-industries.com",coupon:""},storeHeaders)
      version=data.cart.version
    }
    const collected=(await api.post("/store/payment-collections",{cart_id:cart.id},storeHeaders))
      .data.payment_collection
    await api.post("/store/payment-collections/"+collected.id+"/payment-sessions",
      {provider_id:"pp_system_default"},storeHeaders)
    const placed=(await api.post("/store/carts/"+cart.id+"/complete",{},
      market?{headers:{...storeHeaders.headers,"If-Match":'"'+version+'"',
        "Idempotency-Key":randomUUID(),Prefer:"return=representation"}}:storeHeaders)).data.order
    // Market reads the payment relation only when it is asked for; the cases keep reading
    // payment_collections[0].payments[0] exactly as the original did.
    // Blood serves the projection through the same fields selector the paired lane already uses, so
    // the native order keeps the lines the claim helper and the pinned payments read.
    const fields=market?"?fields="+(native?"id,items,":"")+"*payment_collections,*payment_collections.payments":""
    const detail=(await api.get("/admin/orders/"+placed.id+fields,adminHeaders)).data.order
    // shop.fulfill owns the whole order and takes only {status}, so an items list is a 400 there
    // (native/sql/50_fulfill.sql); the transition and its replay key follow parity/order-cancel-completed.
    if (native) await api.post("/admin/orders/"+placed.id+"/fulfillment",{status:"shipped"},
      {...adminHeaders,headers:{...adminHeaders.headers,"Idempotency-Key":randomUUID()}})
    else await admin("orders/"+placed.id+"/fulfillments",{items:[{id:detail.items[0].id,quantity:1}]})
    Object.assign(order,detail)
  }

  const createClaim = async ({ order }) => {
    const claim = (
      await api.post(
        "/admin/claims",
        {
          order_id: order.id,
          type: ClaimType.REPLACE,
          description: "Base claim",
        },
        adminHeaders
      )
    ).data.claim

    await api.post(
      `/admin/claims/${claim.id}/inbound/items`,
      { items: [{ id: order.items[0].id, quantity: 1 }] },
      adminHeaders
    )

    const createdClaim = await api.post(
      `/admin/claims/${claim.id}/request`,
      {},
      adminHeaders
    )

    const returnOrder = createdClaim.data.return
    const returnId = returnOrder.id
    await api.post(`/admin/returns/${returnId}/receive`, {}, adminHeaders)

    let lineItem = returnOrder.items[0].item
    await api.post(
      `/admin/returns/${returnId}/receive-items`,
      {
        items: [
          {
            id: lineItem.id,
            quantity: returnOrder.items[0].quantity,
          },
        ],
      },
      adminHeaders
    )

    await api.post(
      `/admin/returns/${returnId}/receive/confirm`,
      {},
      adminHeaders
    )
  }

  describe(name+" Admin payments",()=>{
    if (guarded!==undefined) after(()=>api.interceptors.request.eject(guarded))
    beforeEach(async()=>{
      for (const reason of (await api.get("/admin/refund-reasons",adminHeaders)
        .then(response=>response.data.refund_reasons,()=>[]))) {
        if (reason.code==="test") await api.delete("/admin/refund-reasons/"+reason.id,adminHeaders)
      }
      await restore()
    })
    cases({api,adminHeaders,order,adminUser,createClaim})
  })
}
