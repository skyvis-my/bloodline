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
  // leaves unrestricted. Admin serves the Store API to a tenant bearer on its retail channel.
  const storeHeaders = market ? {headers:{Authorization:"Bearer alice"}} :
    {headers:{"x-publishable-api-key":
      (await admin("api-keys",{title:"test publishable key",type:"publishable"})).api_key.token}}
  const channel = market ? {id:"retail"} :
    (await admin("sales-channels",{name:"Webshop",description:"channel"})).sales_channel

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

  // The product document Admin keeps has no description, handle or shipping profile member,
  // and one inventory policy spans every variant of a product. The original Small variant
  // tracks the item above while Medium does not, so Admin gets the untracked pair and the
  // location level only feeds the Medusa cart.
  const product = (await admin("products",market ? {
    title: "Medusa T-Shirt",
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

  // The tax module structure collapses to the California default rate the order lines carry.
  // Admin's tax region has no default rate member and its rates are filed by country, so the
  // CADEFAULT row is created on its own instead of read back from a region filter.
  const us = (await admin("tax-regions",{country_code:"us",provider_id:"tp_system"})).tax_region
  const taxRate = market ?
    (await admin("tax-rates",{id:"parity-cadefault",name:"CA Default Rate",
      code:"CADEFAULT",country:"us",rate:5})).taxrate :
    (await api.get(`/admin/tax-rates?tax_region_id=${(await admin("tax-regions",{
      country_code: "us",
      province_code: "ca",
      parent_id: us.id,
      default_tax_rate: {rate:5,name:"CA Default Rate",code:"CADEFAULT"},
    })).tax_region.id}`,adminHeaders)).data.tax_rates
      .find((rate) => rate.is_default && rate.code === "CADEFAULT")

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

  // The original helper returns the Admin view of the completed order. Admin's cart create
  // takes email, region, channel, items, currency and a shipping address only, so the locale
  // and billing address the body carries have no member there, and its checkout prices the
  // cart through the quote call and completes it under the returned version and a fresh
  // idempotency key. No shipping method or payment session step exists on that path.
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
    const cart = (await api.post("/store/carts",
      market ? {...body,locale:undefined,billing_address:undefined} : body,storeHeaders)).data.cart
    let order
    if (market) {
      const quote = (await api.post("/store/carts/"+cart.id+"/quote",
        {email:body.email,country:"us",address:shippingAddressData.address_1,coupon:""},
        storeHeaders)).data.cart
      order = (await api.post(`/store/carts/${cart.id}/complete`,{},{headers:{
        ...storeHeaders.headers,"If-Match":'"'+quote.version+'"',"Idempotency-Key":randomUUID()}})).data.order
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
