import {describe,before} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mts"
import {directories} from "../../currency/currency-fixture.mjs"

const locales=["en-US","fr-FR","de-DE"]
const labels={"en-US":"English (United States)","de-DE":"German (Germany)","fr-FR":"French (France)"}

for (const {name,api,adminHeaders} of directories()) {
  const market=name==="market"
  if(process.env.COMMERCE_SUBJECT==="native" && !market) continue
  const admin=async(path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data
  const region={},salesChannel={},shippingProfile={},product={},taxRate={},shippingOption={}
  const storeHeaders={headers:{}}
  // Every case is a Store call, so the cases run against a shopper client rather than
  // the admin identity, matching the store runners beside it.
  const shopper=api.create({headers:market?{Authorization:"Bearer alice"}:{}})

  async function key(channel){
    const {api_key}=await admin("api-keys",{title:"store cart translation",type:"publishable"})
    await admin("api-keys/"+api_key.id+"/sales-channels",{add:[channel.id]})
    storeHeaders.headers["x-publishable-api-key"]=market?api_key.id:api_key.token
  }

  async function translate(rows){await admin("translations/batch",{create:rows})}

  async function configure(){
    // Medusa seeds the locale catalog at boot; the market server only reports the tags
    // its tenant registered, so they are filed here before the store accepts them.
    if (market) for (const locale of locales) {
      const known=await api.get("/admin/locales/"+locale,
        {...adminHeaders,validateStatus:status=>status===200||status===404})
      if (known.status===404) await admin("locales",{locale,name:labels[locale]})
    }
    const [seed]=(await api.get("/admin/stores",adminHeaders)).data.stores
    await admin("stores/"+seed.id,{supported_locales:locales.map(locale_code=>({locale_code}))})

    const created=await admin("sales-channels",market
      ?{name:"Webshop",id:"parity-channel-"+randomUUID(),kind:"online",currency:"usd"}
      :{name:"Webshop",description:"channel"})
    Object.assign(salesChannel,created.sales_channel??created.channel)
    await key(salesChannel)

    Object.assign(region,(await admin("regions",market
      ?{name:"US",currency_code:"usd"}
      :{name:"US",currency_code:"usd",countries:["us"]})).region)

    Object.assign(shippingProfile,(await admin("shipping-profiles",
      {name:"default",type:"default"})).shipping_profile)

    if (market) {
      const {taxrate}=await admin("tax-rates",{id:"cart-tax-"+randomUUID(),country:"us",
        name:"US Sales Tax",rate:500,code:"US_SALES_TAX",is_default:true})
      Object.assign(taxRate,taxrate)
    } else {
      const zone=(await admin("tax-regions",{country_code:"us",provider_id:"tp_system"})).tax_region
      Object.assign(taxRate,(await admin("tax-rates",{tax_region_id:zone.id,name:"US Sales Tax",
        rate:5,code:"US_SALES_TAX",is_default:true})).tax_rate)
    }
    await translate([
      {reference_id:taxRate.id,reference:"tax_rate",locale_code:"fr-FR",
        translations:{name:"Taxe de vente US"}},
      {reference_id:taxRate.id,reference:"tax_rate",locale_code:"de-DE",
        translations:{name:"US Umsatzsteuer"}},
    ])

    const listed=(await admin("products",{
      title:"Medusa T-Shirt",description:"A comfortable cotton t-shirt",handle:"t-shirt",
      status:"published",sales_channels:[{id:salesChannel.id}],
      options:[{title:"Size",values:["S","M"]}],
      variants:[
        {title:"Small",sku:"SHIRT-S",options:{Size:"S"},manage_inventory:false,
          prices:[{amount:1500,currency_code:"usd"}]},
        {title:"Medium",sku:"SHIRT-M",options:{Size:"M"},manage_inventory:false,
          prices:[{amount:1500,currency_code:"usd"}]},
      ],
      ...(market?{}:{shipping_profile_id:shippingProfile.id}),
    })).product
    // The original beforeAll fixes the variant order the cases index into.
    const small=listed.variants.find(v=>v.title==="Small")
    const medium=listed.variants.find(v=>v.title==="Medium")
    Object.assign(listed,{variants:[small,medium]})
    Object.assign(product,listed)
    await translate([
      {reference_id:product.id,reference:"product",locale_code:"fr-FR",
        translations:{title:"T-Shirt Medusa",description:"Un t-shirt en coton confortable"}},
      {reference_id:product.id,reference:"product",locale_code:"de-DE",
        translations:{title:"Medusa T-Shirt DE",description:"Ein bequemes Baumwoll-T-Shirt"}},
      {reference_id:product.variants[0].id,reference:"product_variant",locale_code:"fr-FR",
        translations:{title:"Petit"}},
      {reference_id:product.variants[0].id,reference:"product_variant",locale_code:"de-DE",
        translations:{title:"Klein"}},
      {reference_id:product.variants[1].id,reference:"product_variant",locale_code:"fr-FR",
        translations:{title:"Moyen"}},
      {reference_id:product.variants[1].id,reference:"product_variant",locale_code:"de-DE",
        translations:{title:"Mittel"}},
    ])
  }

  // The original describe opened a fresh option per case through beforeEach. Nothing in
  // the cases writes to it, so one option and its two translations stand for all three.
  async function shipping(){
    if (market) {
      // Market files an option from its own flat columns instead of a service zone.
      Object.assign(shippingOption,(await admin("shipping-options",{
        id:"parity-ship-"+randomUUID(),name:"Standard Shipping",country:"us",
        currency:"usd",amount:1000})).shipping_option)
    } else {
      const location=(await admin("stock-locations",{name:"translation test location"})).stock_location
      await admin("stock-locations/"+location.id+"/sales-channels",{add:[salesChannel.id]})
      const sets=(await api.post(
        "/admin/stock-locations/"+location.id+"/fulfillment-sets?fields=*fulfillment_sets",
        {name:"Translation-Test-"+shippingProfile.id,type:"test-type"},adminHeaders))
        .data.stock_location.fulfillment_sets
      const zone=(await admin("fulfillment-sets/"+sets[0].id+"/service-zones",{
        name:"Translation-Test-"+shippingProfile.id,
        geo_zones:[{type:"country",country_code:"US"}]})).fulfillment_set.service_zones[0]
      await admin("stock-locations/"+location.id+"/fulfillment-providers",
        {add:["manual_test-provider"]})
      Object.assign(shippingOption,(await admin("shipping-options",{
        name:"Standard Shipping",service_zone_id:zone.id,
        shipping_profile_id:shippingProfile.id,provider_id:"manual_test-provider",
        price_type:"flat",type:{label:"Standard",description:"Standard shipping option",
          code:"standard"},prices:[{currency_code:"usd",amount:1000}],rules:[],
      })).shipping_option)
    }
    await translate([
      {reference_id:shippingOption.id,reference:"shipping_option",locale_code:"fr-FR",
        translations:{name:"Expédition Standard"}},
      {reference_id:shippingOption.id,reference:"shipping_option",locale_code:"de-DE",
        translations:{name:"Standardversand"}},
    ])
  }

  describe(name+" Store Cart Translation API",()=>{
    before(async()=>{
      await configure()
      await shipping()
      assert.ok(storeHeaders.headers["x-publishable-api-key"],"store client needs its key")
    })
    cases({api:shopper,storeHeaders,region,salesChannel,product,shippingOption})
  })
}
