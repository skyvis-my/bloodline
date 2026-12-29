import {describe,before} from "node:test"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const locales=["en-US","fr-FR","de-DE"]
const labels={"en-US":"English (United States)","de-DE":"German (Germany)","fr-FR":"French (France)"}
const ProductStatus={PUBLISHED:"published"}

for(const {api,name,adminHeaders} of directories()){
  const market=name==="market"
  const region={},salesChannel={},shippingProfile={},product={},shippingOption={}
  const storeHeaders={headers:{}}
  // Every pinned case is a Store call, so the bodies run through a shopper client and a
  // publishable key rather than the admin identity and secret key the beforeAll used.
  const shopper=api.create({headers:market?{Authorization:"Bearer alice"}:{}})
  const read=async route=>(await api.get(route,adminHeaders).catch(()=>({data:{}}))).data
  const write=async(method,route,body)=>(await api[method](route,body,adminHeaders)
    .catch(()=>({data:{}}))).data
  const fill=(target,value)=>{
    for(const key of Object.keys(target)) delete target[key]
    return Object.assign(target,value??{})
  }

  async function seed(note){
    // Medusa seeds the locale catalog at boot; the market server only reports the tags its
    // tenant registered, so they are filed here before the store accepts them.
    if(market) for(const locale of locales){
      const known=await api.get("/admin/locales/"+locale,
        {...adminHeaders,validateStatus:status=>status===200||status===404})
      if(known.status===404) await write("post","/admin/locales",{locale,name:labels[locale]})
    }
    const [store]=(await read("/admin/stores")).stores??[]
    if(!store?.id) note("no store accepted the supported locales")
    else await write("post","/admin/stores/"+store.id,
      {supported_locales:locales.map(locale_code=>({locale_code}))})

    if(!salesChannel.id){
      const made=(await write("post","/admin/sales-channels",
        {name:"first channel",description:"channel"})).sales_channel
      const list=await read("/admin/sales-channels")
      const listed=list.sales_channels??list.channels??[]
      fill(salesChannel,made??listed[0])
      if(!salesChannel.id) note("the first channel was not created")
    }
    const key=(await write("post","/admin/api-keys",
      {title:"Shipping translation",type:"publishable"})).api_key
    const token=market?key?.id:key?.token
    if(!token) note("no publishable key was created for the store client")
    else storeHeaders.headers["x-publishable-api-key"]=token
    await write("post",`/admin/api-keys/${key?.id}/sales-channels`,{add:[salesChannel.id]})

    if(!region.id){
      // An earlier parity suite keeps a US region on both servers and neither rewinds, so the
      // pinned copy falls back to the standing one when the create is refused.
      const made=(await write("post","/admin/regions",
        {name:"US",currency_code:"usd",countries:["US"]})).region
      const listed=(await read("/admin/regions")).regions??[]
      fill(region,made??listed.find(entry=>(entry.countries??[]).some(({iso_2:iso2})=>iso2==="us"))
        ??listed.find(({country})=>country==="us")??listed.find(entry=>
          (entry.currency_code??entry.currency)==="usd"))
      if(!region.id) note("a US region for the carts was not created")
    }
    if(!shippingProfile.id){
      const made=(await write("post","/admin/shipping-profiles",{name:"Test",type:"default"}))
        .shipping_profile
      fill(shippingProfile,made??((await read("/admin/shipping-profiles")).shipping_profiles??[])
        .find(({type})=>type==="default"))
      if(!shippingProfile.id) note("the Test shipping profile was not created")
    }
    if(!product.id){
      const variants=[{title:"Test variant",manage_inventory:false,
        prices:[{currency_code:"usd",amount:100}],options:{size:"large",color:"green"}}]
      // market keeps no shipping profile beside variants, so its copy omits the field.
      fill(product,(await write("post","/admin/products",{
        title:"Test fixture",status:ProductStatus.PUBLISHED,
        options:[{title:"size",values:["large","small"]},{title:"color",values:["green"]}],
        ...(!market?{shipping_profile_id:shippingProfile.id}:{}),variants})).product)
      if(!product.id) note("the published product was not created")
    }

    if(!shippingOption.id){
      if(market){
        // market files an option from its own flat columns instead of a service zone, so the
        // location, fulfillment set, zone and provider link the pinned body needs are not built.
        fill(shippingOption,(await write("post","/admin/shipping-options",{
          id:"parity-ship-"+randomUUID(),name:"Test shipping option",
          country:"us",currency:"usd",amount:1000})).shipping_option)
      } else {
        const location=(await write("post","/admin/stock-locations",{name:"test location"}))
          .stock_location
        await write("post",`/admin/stock-locations/${location?.id}/sales-channels`,
          {add:[salesChannel.id]})
        const sets=(await write("post",
          `/admin/stock-locations/${location?.id}/fulfillment-sets?fields=*fulfillment_sets`,
          {name:"Test",type:"test-type"})).stock_location?.fulfillment_sets
        const zone=(await write("post",`/admin/fulfillment-sets/${sets?.[0]?.id}/service-zones`,
          {name:"Test",geo_zones:[{type:"country",country_code:"us"},
            {type:"country",country_code:"dk"}]})).fulfillment_set
        // The pinned body names manual_test-provider, which start-medusa.sh only installs under
        // MARKET_SHIPPING_SUITE, so the app's seeded manual provider stands in for it.
        await write("post",`/admin/stock-locations/${location?.id}/fulfillment-providers`,
          {add:["manual_manual"]})
        fill(shippingOption,(await write("post","/admin/shipping-options",{
          name:"Test shipping option",service_zone_id:zone?.service_zones?.[0]?.id,
          shipping_profile_id:shippingProfile.id,provider_id:"manual_manual",price_type:"flat",
          type:{label:"Test type",description:"Test description",code:"test-code"},
          prices:[{currency_code:"usd",amount:1000},{region_id:region.id,amount:1100}],
          rules:[]})).shipping_option)
      }
      if(!shippingOption.id) note("the Test shipping option was not created")
    }

    // The pinned beforeAll writes each translation once and every case only reads them.
    if(shippingOption.id&&region.id&&product.id) await write("post","/admin/translations/batch",{
      create:[
        {reference_id:shippingOption.id,reference:"shipping_option",locale_code:"fr-FR",
          translations:{name:"Option d'expédition test"}},
        {reference_id:shippingOption.id,reference:"shipping_option",locale_code:"de-DE",
          translations:{name:"Test-Versandoption"}}]})
    else note("the translation batch needs records the servers refused")
  }

  describe(name+" Store Shipping Option Translation API",()=>{
    before(async t=>{await seed(message=>t.diagnostic(message))})
    cases({api:shopper,storeHeaders,region,salesChannel,product,shippingOption})
  })
}
