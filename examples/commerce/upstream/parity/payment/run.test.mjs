import {describe,beforeEach} from "node:test"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const ClaimType = {REPLACE: "replace"}

for (const {api,name,adminHeaders} of directories()) {
  const market=name==="market"
  const order={}
  const adminUser={}
  const storeHeaders={headers:market?{Authorization:"Bearer alice"}:{}}
  const admin=async(path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data

  // The original suite authenticates as the admin it created and reads that id off every
  // capture. This harness authenticates with a secret api key, so the author is the tenant's
  // own first admin user, which is the identity the servers record for an admin request.
  Object.assign(adminUser,(await api.get("/admin/users",adminHeaders)
    .then(response=>response.data.users,()=>[]))[0]??{})

  const salesChannel=market?{id:"retail"}
    :(await admin("sales-channels",{name:"payment channel",description:"channel"})).sales_channel
  const region=(await admin("regions",market
    ?{name:"Test region",currency_code:"usd"}
    :{name:"Test region",currency_code:"usd",payment_providers:["pp_system_default"]})).region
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
    ?{id:"payment-location",name:"test location",country:"us"}
    :{name:"test location"})).stock_location
  await admin("stock-locations/"+stockLocation.id+"/sales-channels",{add:[salesChannel.id],remove:[]})
  const inventoryItem=(await admin("inventory-items",{sku:"test-variant",requires_shipping:false})).inventory_item
  // One level stands in for the seeder's ten units per order: the cases below share this
  // catalog across fourteen checkouts instead of restoring a snapshot before each test.
  await admin("inventory-items/"+inventoryItem.id+"/location-levels",market
    ?{id:"payment-level",location:stockLocation.id,available:1000,reserved:0}
    :{location_id:stockLocation.id,stocked_quantity:1000})
  const product=(await admin("products",{
    title:`Test fixture ${stockLocation.id}`,status:"published",
    sales_channels:[{id:salesChannel.id}],
    options:[{title:"size",values:["large","small"]},{title:"color",values:["green"]}],
    variants:[{title:"Test variant",sku:"test-variant",
      prices:[{currency_code:"usd",amount:100}],options:{size:"large",color:"green"}}]
  })).product
  await admin("products/"+product.id+"/variants/"+product.variants[0].id+"/inventory-items",
    {inventory_item_id:inventoryItem.id,required_quantity:1})
  const sets=(await admin("stock-locations/"+stockLocation.id+
    "/fulfillment-sets?fields=*fulfillment_sets",{name:"Test payment",type:"payment-type"}))
    .stock_location.fulfillment_sets
  await admin("fulfillment-sets/"+sets[0].id+"/service-zones",
    {name:"Test payment",geo_zones:[{type:"country",country_code:"us"}]})
  await admin("stock-locations/"+stockLocation.id+"/fulfillment-providers",{add:["manual_manual"]})

  // The suite restores the database before each test, so every case starts from the same
  // fulfilled order holding one authorized payment of 100. Re-running the checkout is the
  // only way to reach that state again once a capture or a refund has moved the money.
  const restore=async()=>{
    const cart=(await api.post("/store/carts",{
      currency_code:"usd",email:"tony@stark-industries.com",region_id:region.id,
      sales_channel_id:salesChannel.id,items:[{quantity:1,variant_id:product.variants[0].id}],
      ...(market?{}:{
        shipping_address:{address_1:"test address 1",address_2:"test address 2",city:"ny",
          country_code:"us",province:"ny",postal_code:"94016"},
        billing_address:{address_1:"test billing address 1",address_2:"test billing address 2",
          city:"ny",country_code:"us",province:"ny",postal_code:"94016"},
      })
    },storeHeaders)).data.cart
    let version
    if (market) {
      const {data}=await api.post("/store/carts/"+cart.id+"/quote",
        {country:"us",address:"1 Main St",email:"tony@stark-industries.com",coupon:""},storeHeaders)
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
    const detail=(await api.get("/admin/orders/"+placed.id+(market?"?fields=+payment_collections.payments":""),
      adminHeaders)).data.order
    await admin("orders/"+placed.id+"/fulfillments",{items:[{id:detail.items[0].id,quantity:1}]})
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
