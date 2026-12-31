import {describe,before,beforeEach} from "node:test"
import {setTimeout} from "node:timers/promises"
import {cases} from "./cases.mts"
import {directories} from "../../currency/currency-fixture.mjs"
import {paymentModule} from "../../payments/payment-module.mjs"

const pendingAuthProviderId = "pp_pending-auth_pending-auth"
// The reference server mounts the provider under its module identifier, so the hook path drops the
// pp_ prefix the session-facing id carries.
const webhookProviderPath = "pending-auth_pending-auth"
const PaymentActions = {AUTHORIZED:"authorized",SUCCESSFUL:"successful",PENDING:"pending",FAILED:"failed"}
const shippingAddressData = {address_1:"test address 1",address_2:"test address 2",city:"SF",
  country_code:"US",province:"CA",postal_code:"94016"}

// Every declaration below drives a pending-authorization provider through an inbound provider
// callback. The native lane does reach pending_authorization, but only through provider_id "external"
// (native/http/provider_payment.blood:83) and mounts no /hooks/payment/:provider route, so the
// callback leg has nothing to hit and that lane stays skipped until slice 13's handoff lands. The
// pinned bodies are unchanged, so the reference lane measures the real upstream contract.
const NATIVE_BLOCKED =
  "native store session takes provider_id external rather than pp_pending-auth_pending-auth and serves no /hooks/payment/:provider"

for (const {api,name,adminHeaders} of directories()) {
  const market = name === "market"
  const storeHeaders = {headers:market?{Authorization:"Bearer alice"}:{}}
  const storeHeadersWithCustomer = {headers:market?{Authorization:"Bearer bob"}:{}}
  const region = {}
  const salesChannel = {}
  const product = {}
  const shippingOption = {}
  const cart = {}
  const {Modules,getContainer} = paymentModule(market,api,adminHeaders)
  const appContainer = getContainer()
  const admin = async (path,body) => (await api.post("/admin/"+path,body,adminHeaders)).data

  // The original polls the admin order read until the webhook settles and fails the case on
  // timeout, so an intermediate status is a failure rather than a silent pass.
  async function waitForPaymentStatus(orderId,expectedStatus,maxWaitMs = 10000) {
    const start = Date.now()
    while (Date.now() - start < maxWaitMs) {
      const order = (await api.get("/admin/orders/"+orderId+"?fields=+payment_status",adminHeaders)).data.order
      if (order.payment_status === expectedStatus) return order
      await setTimeout(500)
    }
    throw new Error(`Timed out waiting for payment_status to become "${expectedStatus}"`)
  }

  async function prepare() {
    Object.assign(salesChannel, market ? {id:"retail"}
      : (await admin("sales-channels",{name:"Resume SC",description:"Resume SC"})).sales_channel)
    const profile = market ? {}
      : (await admin("shipping-profiles",{name:"Resume",type:"default"})).shipping_profile

    if (!market) {
      const key = (await admin("api-keys",{title:"Payment store resume",type:"publishable"})).api_key
      await admin("api-keys/"+key.id+"/sales-channels",{add:[salesChannel.id],remove:[]})
      storeHeaders.headers["x-publishable-api-key"] = key.token
      const email = "resume@parity.test", password = "secret_password"
      const signup = (await api.post("/auth/customer/emailpass/register",{email,password})).data.token
      await api.post("/store/customers",{email,first_name:"Ada",last_name:"Lovelace",metadata:{}},
        {headers:{...storeHeaders.headers,authorization:"Bearer "+signup}})
      const token = (await api.post("/auth/customer/emailpass",{email,password})).data.token
      storeHeadersWithCustomer.headers = {...storeHeaders.headers,authorization:"Bearer "+token}
    }

    Object.assign(region,(await admin("regions",market
      ? {name:"Test Region",currency_code:"usd"}
      : {payment_providers:["pp_system_default",pendingAuthProviderId],name:"Test Region",
        currency_code:"usd",countries:["US"],automatic_taxes:false})).region)
    // Market enables a provider on an existing region rather than in its create body.
    if (market) await admin("regions/"+region.id,{payment_providers:["pp_system_default",pendingAuthProviderId]})

    Object.assign(product,(await admin("products",{
      title:"Test Product",status:"published",sales_channels:[{id:salesChannel.id}],
      options:[{title:"Size",values:["S"]}],
      variants:[{title:"Test Variant",sku:"resume-variant",options:{Size:"S"},
        manage_inventory:false,prices:[{currency_code:"usd",amount:1500}]}],
      ...(!market?{shipping_profile_id:profile.id}:{}),
    })).product)
    if (market) return

    // The original selects a shipping method before completing, so the fulfillment leg has to
    // exist: location, set, country zone, provider and a priced option on the same profile.
    const location = (await admin("stock-locations",{name:"resume location"})).stock_location
    await admin("stock-locations/"+location.id+"/sales-channels",{add:[salesChannel.id],remove:[]})
    const sets = (await admin("stock-locations/"+location.id+"/fulfillment-sets?fields=*fulfillment_sets",
      {name:"Test Set",type:"test-type"})).stock_location.fulfillment_sets
    const zone = (await admin("fulfillment-sets/"+sets[0].id+"/service-zones",
      {name:"Test Zone",geo_zones:[{type:"country",country_code:"US"}]})).fulfillment_set
    await admin("stock-locations/"+location.id+"/fulfillment-providers",{add:["manual_test-provider"]})
    Object.assign(shippingOption,(await admin("shipping-options",{
      name:"Test Shipping",service_zone_id:zone.service_zones[0].id,shipping_profile_id:profile.id,
      provider_id:"manual_test-provider",price_type:"flat",
      type:{label:"Test",description:"Test",code:"resume-code"},
      prices:[{currency_code:"usd",amount:1000}],rules:[],
    })).shipping_option)
  }

  // The original opens one cart in the shared setup and completes it inside each case, which would
  // hand a completed cart to the next case. Every case takes a fresh cart here instead.
  async function open() {
    if (market) return
    Object.assign(cart,(await api.post("/store/carts",{
      currency_code:"usd",sales_channel_id:salesChannel.id,region_id:region.id,
      shipping_address:shippingAddressData,
      items:[{variant_id:product.variants[0].id,quantity:1}],
    },storeHeadersWithCustomer)).data.cart)
    await api.post("/store/carts/"+cart.id+"/shipping-methods",
      {option_id:shippingOption.id},storeHeaders)
  }

  describe(name+" payment store resume", {skip:market?NATIVE_BLOCKED:false}, () => {
    before(prepare)
    beforeEach(open)
    cases({api,adminHeaders,storeHeaders,storeHeadersWithCustomer,appContainer,Modules,PaymentActions,
      pendingAuthProviderId,webhookProviderPath,waitForPaymentStatus,setTimeout,
      cart,region,salesChannel,product,shippingOption})
  })
}
