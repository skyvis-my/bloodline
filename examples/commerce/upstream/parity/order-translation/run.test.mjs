import {before,describe} from "node:test"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const locales = ["en-US","fr-FR","de-DE"]
const labels = {"en-US":"English (United States)","de-DE":"German (Germany)","fr-FR":"French (France)"}
const shippingAddressData = {
  address_1: "test address 1",
  address_2: "test address 2",
  city: "SF",
  country_code: "us",
  province: "CA",
  postal_code: "94016",
}

// The original beforeAll resolves the tax, store and translation modules and seeds one
// shippable, payable cart line. Each step below reaches the same state through Admin and
// Store HTTP, the way these paired runners do, and keeps the upstream body wherever both
// servers take it.
async function prepare({name,api,adminHeaders,shippingOption}) {
  const market = name==="market"
  const admin = async (path,body) => (await api.post("/admin/"+path,body,adminHeaders)).data

  // Admin answers a locale tag only once its registry holds it, so the three codes the
  // cases translate into are registered before the store accepts them. Medusa seeds the
  // same tags from the translation module loader at boot.
  if (market) for (const locale of locales) {
    const known = await api.get("/admin/locales/"+locale,
      {...adminHeaders,validateStatus:status=>status===200||status===404})
    if (known.status===404) await admin("locales",{locale,name:labels[locale]})
  }
  const listed = await api.get("/admin/stores",adminHeaders)
  const store = listed.data.stores[0] ??
    (await admin("stores",{id:"primary",name:"Primary",country:"us",currency:"usd",active:true})).store
  await api.post("/admin/stores/"+store.id,
    {supported_locales:locales.map(locale_code => ({locale_code}))},adminHeaders)

  // Upstream mints a publishable key with no sales channel, which Medusa's scope middleware
  // leaves unrestricted. Market files no channel of its own and its channel attach 404s on an
  // unknown channel, while its store cart only names a channel through a key scoped to that
  // channel, so the retail channel is registered under a fixed id and attached to a fresh key.
  const mint = async (path,body) => (await api.post("/admin/"+path,body,
    {...adminHeaders,validateStatus:status=>status<300||status===409})).data
  const channel = market ? {id:"retail"} :
    (await admin("sales-channels",{name:"Webshop",description:"channel"})).sales_channel
  const storeHeaders = market ? {headers:{Authorization:"Bearer alice"}} :
    {headers:{"x-publishable-api-key":
      (await admin("api-keys",{title:"test publishable key",type:"publishable"})).api_key.token}}
  if (market) {
    await mint("sales-channels",{id:channel.id,name:"Order retail",kind:"retail",currency:"usd"})
    const {api_key} = await mint("api-keys",{title:"Order translations",type:"publishable"})
    await mint("api-keys/"+api_key.id+"/sales-channels",{add:[channel.id]})
    storeHeaders.headers["x-publishable-api-key"] = api_key.id
  }

  // An admin order command is guarded: it answers 400 with no idempotency key and replays a
  // repeated one. The pinned cases carry neither, so every order command leaves this file with a
  // key of its own while the plain admin reads stay untouched.
  api.interceptors.request.use((config) => {
    const command = (config.method ?? "").toLowerCase() === "post" &&
      (config.url ?? "").startsWith("/admin/orders/")
    if (command && !config.headers.get("Idempotency-Key")) {
      config.headers.set("Idempotency-Key", randomUUID())
    }
    return config
  })

  const region = (await admin("regions",{
    payment_providers: ["pp_system_default"],
    name: "US",
    currency_code: "usd",
    countries: ["us"],
  })).region
  const shippingProfile = (await admin("shipping-profiles",
    {name:"default",type:"default"})).shipping_profile
  const stockLocation = (await admin("stock-locations",{name:"test location"})).stock_location
  const inventoryItem = (await admin("inventory-items",{sku:"test-variant"})).inventory_item

  // Admin files a level under an id it is given and splits stocked into available and
  // reserved quantity; Medusa takes the location id and a single stocked figure.
  await admin("inventory-items/"+inventoryItem.id+"/location-levels",market ?
    {id:"level-test-variant",location:stockLocation.id,available:100,reserved:0} :
    {location_id:stockLocation.id,stocked_quantity:100})
  await admin("stock-locations/"+stockLocation.id+"/sales-channels",
    market ? {add:[channel.id],remove:[]} : {add:[channel.id]})
  // Market only delivers from a location that carries the provider its option selects, and
  // the disposable database seeds exactly manual_manual.
  if (market) await admin("stock-locations/"+stockLocation.id+"/fulfillment-providers",
    {add:["manual_manual"]})

  // Market keeps the description and handle the pinned cases translate from once the body also
  // carries its variants, and one inventory policy spans every variant of a product. The
  // original Small variant tracks the item above while Medium does not, so Market gets the
  // untracked pair and the location level only feeds the Medusa cart.
  const product = (await admin("products",market ? {
    title: "Medusa T-Shirt",
    description: "A comfortable cotton t-shirt",
    handle: "t-shirt",
    status: "published",
    sales_channels: [{id:channel.id}],
    options: [{title:"Size",values:["S","M"]}],
    variants: [
      {title:"Small",sku:"SHIRT-S",options:{Size:"S"},manage_inventory:false,
        prices:[{amount:1500,currency_code:"usd"}]},
      {title:"Medium",sku:"SHIRT-M",options:{Size:"M"},manage_inventory:false,
        prices:[{amount:1500,currency_code:"usd"}]},
    ],
  } : {
    title: "Medusa T-Shirt",
    description: "A comfortable cotton t-shirt",
    handle: "t-shirt",
    status: "published",
    shipping_profile_id: shippingProfile.id,
    options: [{title:"Size",values:["S","M"]}],
    variants: [
      {
        title: "Small",
        sku: "SHIRT-S",
        options: { Size: "S" },
        inventory_items: [{inventory_item_id:inventoryItem.id,required_quantity:1}],
        prices: [{amount:1500,currency_code:"usd"}],
      },
      {
        title: "Medium",
        sku: "SHIRT-M",
        options: { Size: "M" },
        manage_inventory: false,
        prices: [{amount:1500,currency_code:"usd"}],
      },
    ],
  })).product
  const variantSmall = product.variants.find((v) => v.title === "Small")
  const variantMedium = product.variants.find((v) => v.title === "Medium")
  product.variants = [variantSmall,variantMedium]

  // A Medusa shipping option needs a fulfillment set, a service zone and the provider the
  // disposable server installs. Admin's option is a country price with no provider or zone,
  // and its Store selection only accepts the single option the store publishes, so the
  // fulfillment chain is built on Medusa alone and the option name is what both servers keep.
  if (market) {
    Object.assign(shippingOption,(await admin("shipping-options",{
      id:"parity-shipping-option",name:"Test shipping option",
      country:"us",currency:"usd",amount:1000})).shipping_option)
  } else {
    const sets = (await api.post(
      `/admin/stock-locations/${stockLocation.id}/fulfillment-sets?fields=*fulfillment_sets`,
      {name:"Test",type:"test-type"},adminHeaders)).data.stock_location.fulfillment_sets
    const fulfillmentSet = (await admin(
      `fulfillment-sets/${sets[0].id}/service-zones`,
      {name:"Test",geo_zones:[{type:"country",country_code:"us"}]})).fulfillment_set
    await admin(`stock-locations/${stockLocation.id}/fulfillment-providers`,
      {add:["manual_manual"]})
    Object.assign(shippingOption,(await admin("shipping-options",{
      name: "Test shipping option",
      service_zone_id: fulfillmentSet.service_zones[0].id,
      shipping_profile_id: shippingProfile.id,
      provider_id: "manual_manual",
      price_type: "flat",
      type: {label:"Test type",description:"Test description",code:"test-code"},
      prices: [{currency_code:"usd",amount:1000}],
      rules: [],
    })).shipping_option)
  }

  // A translation only reaches the order when it is filed under the id the order itself carries,
  // so an option or a rate that answers without one fails here instead of silently seeding wording
  // no read can look up.
  if (!shippingOption.id) throw new Error("shipping option seeded without an id to translate against")

  // The tax module structure collapses to the California default rate the order lines carry.
  // Market keeps one flat rate registry whose country-only create files its own region, holds
  // the rate column in basis points and reaches a line only through a default rate, so CADEFAULT
  // is filed at 500 bps and read back from the unfiltered list. Medusa seeds it as the province
  // default and is read through the region filter it returns.
  let taxRate
  if (market) {
    await admin("tax-rates",{id:"parity-cadefault",name:"CA Default Rate",
      code:"CADEFAULT",country:"us",rate:500,is_default:true})
    taxRate = ((await api.get("/admin/tax-rates",adminHeaders)).data.taxrates ?? [])
      .find((rate) => rate.code === "CADEFAULT")
  } else {
    const us = (await admin("tax-regions",{country_code:"us",provider_id:"tp_system"})).tax_region
    taxRate = (await api.get(`/admin/tax-rates?tax_region_id=${(await admin("tax-regions",{
      country_code: "us",
      province_code: "ca",
      parent_id: us.id,
      default_tax_rate: {rate:5,name:"CA Default Rate",code:"CADEFAULT"},
    })).tax_region.id}`,adminHeaders)).data.tax_rates
      .find((rate) => rate.is_default && rate.code === "CADEFAULT")
  }
  if (!taxRate?.id) throw new Error("CADEFAULT tax rate not readable, so its wording cannot be linked")

  await admin("translations/batch",{
    create: [
      {
        reference_id: product.id,
        reference: "product",
        locale_code: "fr-FR",
        translations: {
          title: "T-Shirt Medusa",
          description: "Un t-shirt en coton confortable",
        },
      },
      {
        reference_id: product.id,
        reference: "product",
        locale_code: "de-DE",
        translations: {
          title: "Medusa T-Shirt DE",
          description: "Ein bequemes Baumwoll-T-Shirt",
        },
      },
      {
        reference_id: product.variants[0].id,
        reference: "product_variant",
        locale_code: "fr-FR",
        translations: { title: "Petit" },
      },
      {
        reference_id: product.variants[0].id,
        reference: "product_variant",
        locale_code: "de-DE",
        translations: { title: "Klein" },
      },
      {
        reference_id: product.variants[1].id,
        reference: "product_variant",
        locale_code: "fr-FR",
        translations: { title: "Moyen" },
      },
      {
        reference_id: product.variants[1].id,
        reference: "product_variant",
        locale_code: "de-DE",
        translations: { title: "Mittel" },
      },
      {
        reference_id: shippingOption.id,
        reference: "shipping_option",
        locale_code: "fr-FR",
        translations: {
          name: "Option d'expédition de test",
        },
      },
      {
        reference_id: shippingOption.id,
        reference: "shipping_option",
        locale_code: "de-DE",
        translations: {
          name: "Test-Versandoption",
        },
      },
      {
        reference_id: taxRate.id,
        reference: "tax_rate",
        locale_code: "fr-FR",
        translations: {
          name: "Taux par défaut CA",
        },
      },
      {
        reference_id: taxRate.id,
        reference: "tax_rate",
        locale_code: "de-DE",
        translations: {
          name: "CA Standardsteuersatz",
        },
      },
    ],
  })

  // The original helper returns the Admin view of the completed order. Both servers take the
  // pinned body, so the locale a case asks for reaches the cart and is copied onto the order at
  // completion. Market prices the cart through its quote call, selects the shipping option the
  // order carries there, and completes under the returned version, a fresh idempotency key and a
  // representation preference, once a system session backs the payment collection.
  return async (locale) => {
    const body = {
      currency_code: "usd",
      email: "test@example.com",
      region_id: region.id,
      sales_channel_id: channel.id,
      locale,
      shipping_address: shippingAddressData,
      billing_address: shippingAddressData,
      items: [{ variant_id: product.variants[0].id, quantity: 1 }],
    }
    const cart = (await api.post("/store/carts",body,storeHeaders)).data.cart
    let order
    if (market) {
      const quote = (await api.post("/store/carts/"+cart.id+"/quote",
        {email:body.email,country:"us",address:shippingAddressData.address_1,coupon:"",
          option_id:shippingOption.id},storeHeaders)).data.cart
      // Completion refuses a cart whose collection holds no authorized session.
      const paymentCollection = (await api.post("/store/payment-collections",
        {cart_id:cart.id},storeHeaders)).data.payment_collection
      await api.post(`/store/payment-collections/${paymentCollection.id}/payment-sessions`,
        {provider_id:"pp_system_default"},storeHeaders)
      order = (await api.post(`/store/carts/${cart.id}/complete`,{},{headers:{
        ...storeHeaders.headers,"If-Match":'"'+quote.version+'"',"Idempotency-Key":randomUUID(),
        Prefer:"return=representation"}})).data.order
    } else {
      await api.post(`/store/carts/${cart.id}/shipping-methods`,
        {option_id:shippingOption.id},storeHeaders)
      const paymentCollection = (await api.post("/store/payment-collections",
        {cart_id:cart.id},storeHeaders)).data.payment_collection
      await api.post(`/store/payment-collections/${paymentCollection.id}/payment-sessions`,
        {provider_id:"pp_system_default"},storeHeaders)
      order = (await api.post(`/store/carts/${cart.id}/complete`,{},storeHeaders)).data.order
    }
    return (await api.get(`/admin/orders/${order.id}`,adminHeaders)).data.order
  }
}

for (const server of directories()) describe(server.name+" Admin Order Translation API", () => {
  const shippingOption = {}
  let createOrderFromCart
  before(async () => { createOrderFromCart = await prepare({...server,shippingOption}) })
  cases({api:server.api,adminHeaders:server.adminHeaders,shippingOption,
    createOrderFromCart:(locale) => createOrderFromCart(locale)})
})
