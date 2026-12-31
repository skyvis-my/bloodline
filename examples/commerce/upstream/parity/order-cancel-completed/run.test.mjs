import {describe,after} from "node:test"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {orderCheckout} from "../order-read/checkout.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const native = process.env.COMMERCE_SUBJECT === "native"

// The original suite seeds with createOrderSeeder, which needs a module container to mint a
// publishable key, link the variant to its inventory item and build a manual shipping option.
// The pinned server registers no manual fulfillment provider and no tax structure, so both servers
// seed the same order over HTTP instead: region, channel, published variant, cart, payment session
// and completion. Market refuses to complete an order before every line is delivered, so that side
// ships and delivers it first, and its guarded commands need an idempotency key and a quoted cart
// version that the original requests never carry.
//
// The native subject seeds no retail channel, no country for its stock location and no storefront
// key, and completion needs the manual option those rows carry, so it reuses the shared checkout
// instead of filing them here. That helper returns a factory, so every case seeds one real delivered
// order. Admin completion is a keyed command here and refuses an order that is already completed, so
// the seed stops at delivered and leaves the guarded complete to the pinned case.
for (const {api,name,adminHeaders,storeHeaders: shopper} of directories()) {
  const market = name === "market"
  const email = "tony@stark-industries.com"
  const admin = async (path,body) => (await api.post("/admin/"+path,body,adminHeaders)).data
  const channel = async () => {
    const data = market
      ? await admin("sales-channels",{name:"Cancel channel",id:"cancel-retail",kind:"retail",currency:"usd"})
      : await admin("sales-channels",{name:"Cancel channel",description:"channel"})
    return data.sales_channel ?? data.channel
  }
  // Market records every guarded admin command under a key the original request omits.
  const observer = market ? api.interceptors.request.use(config => {
    if (/^\/admin\/orders\/[^/]+\/complete$/.test(config.url ?? ""))
      config.headers["Idempotency-Key"] = randomUUID()
    return config
  }) : undefined

  const checkout = native ? await orderCheckout({api,adminHeaders,storeHeaders: shopper}) : undefined

  let region, salesChannel, product, storeHeaders
  if (!native) {
    region = (await admin("regions",{name:"Cancel US",currency_code:"usd",
      payment_providers:["pp_system_default"]})).region
    salesChannel = await channel()
    storeHeaders = {headers: market ? {Authorization:"Bearer alice"} : {}}
    if (!market) {
      const {api_key} = await admin("api-keys",{title:"Cancel storefront",type:"publishable"})
      await admin("api-keys/"+api_key.id+"/sales-channels",{add:[salesChannel.id]})
      storeHeaders.headers["x-publishable-api-key"] = api_key.token
    }
    product = (await admin("products",{
      title:"Cancel fixture",status:"published",sales_channels:[{id:salesChannel.id}],
      options:[{title:"size",values:["large"]}],
      variants:[{title:"large",sku:"cancel-variant",options:{size:"large"},manage_inventory:false,
        prices:[{currency_code:"usd",amount:100}]}]
    })).product
  }

  async function createOrderSeeder() {
    if (native) {
      const {placed,detail} = await checkout()
      // One key per guarded command, so the delivery records itself and never replays the shipment
      // filed ahead of it.
      for (const status of ["shipped","delivered"])
        await api.post("/admin/orders/"+placed.id+"/fulfillment",{status},
          {...adminHeaders,headers:{...adminHeaders.headers,"Idempotency-Key":randomUUID()}})
      return {order: await detail()}
    }
    const cart = (await api.post("/store/carts",{region_id:region.id,
      sales_channel_id:salesChannel.id,email,
      items:[{quantity:1,variant_id:product.variants[0].id}]},storeHeaders)).data.cart
    let version
    if (market) {
      // Market freezes the total the completion is checked against in the quote step.
      version = (await api.post("/store/carts/"+cart.id+"/quote",
        {email,address:"1 Main St",country:"us",coupon:""},storeHeaders)).data.cart.version
    }
    const collection = (await api.post("/store/payment-collections",
      {cart_id:cart.id},storeHeaders)).data.payment_collection
    await api.post("/store/payment-collections/"+collection.id+"/payment-sessions",
      {provider_id:"pp_system_default"},storeHeaders)
    const complete = market ? {headers:{...storeHeaders.headers,
      "If-Match":'"'+version+'"',"Idempotency-Key":randomUUID(),Prefer:"return=representation"}} : storeHeaders
    const {order} = (await api.post("/store/carts/"+cart.id+"/complete",{},complete)).data
    if (market) for (const status of ["shipped","delivered"])
      await admin("orders/"+order.id+"/fulfillment",{status})
    return {order:(await api.get("/admin/orders/"+order.id,adminHeaders)).data.order}
  }

  describe(name+" Admin cancel completed orders", () => {
    if (observer !== undefined) after(() => api.interceptors.request.eject(observer))
    // The seed helper only answers over HTTP, so nothing resolves through the container.
    cases({api,adminHeaders,container:null,createOrderSeeder})
  })
}
