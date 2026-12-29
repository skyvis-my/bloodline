import {describe,beforeEach,after} from "node:test"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const locales=["en-US","fr-FR","de-DE"]
const labels={"en-US":"English (United States)","de-DE":"German (Germany)","fr-FR":"French (France)"}

for(const {api,name,adminHeaders} of directories()){
  const market=name==="market"
  const region={}
  const salesChannel={}
  const shippingProfile={}
  const stockLocation={}
  const product={}
  const shippingOption={}
  const taxRate={}
  const drafts=[]
  let translated=false

  const read=async route=>(await api.get(route,adminHeaders).catch(()=>({data:{}}))).data
  const write=async(method,route,body)=>(await api[method](route,body,adminHeaders)
    .catch(()=>({data:{}}))).data
  const fill=(target,value)=>{
    for(const key of Object.keys(target)) delete target[key]
    return Object.assign(target,value??{})
  }

  // The pinned beforeAll builds the graph once against a database snapshot that every case
  // rewinds to. Nothing here rewinds, and the suites ahead of this one keep their own US
  // region, default shipping profile and store locales, so each record is filed once and then
  // reused. A refused pinned body is named on the case instead of being turned into a
  // substitute shape or a shared failure.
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
      fill(salesChannel,(await write("post","/admin/sales-channels",
        {name:"Webshop",description:"channel"})).sales_channel)
      if(!salesChannel.id) note("the Webshop sales channel was not created")
    }
    if(!region.id){
      // A market draft only opens against the store region, whose id is reg_<country>, and the
      // upstream body mints a random id there. Medusa refuses a second region for the US once
      // an earlier suite has filed one, so its existing US region stands in for the new copy.
      const created=(await write("post","/admin/regions",market
        ?{id:"reg_us",name:"US",country:"us",currency:"usd",tax_bps:0}
        :{name:"US",currency_code:"usd",countries:["us"]})).region
      const listed=(await read("/admin/regions")).regions??[]
      const kept=market
        ?(await read("/admin/regions/reg_us")).region??listed.find(({id})=>id==="reg_us")
        :listed.find(({currency_code:code,countries})=>code==="usd"&&
          (countries??[]).some(({iso_2:iso2})=>iso2==="us"))
      fill(region,created??kept)
      if(!region.id) note("a US region for the draft orders was not created")
    }
    if(!shippingProfile.id){
      const created=(await write("post","/admin/shipping-profiles",
        {name:"default",type:"default"})).shipping_profile
      fill(shippingProfile,created??((await read("/admin/shipping-profiles")).shipping_profiles??[])
        .find(({type})=>type==="default"))
      if(!shippingProfile.id) note("the default shipping profile was not created")
    }
    if(!stockLocation.id) fill(stockLocation,(await write("post","/admin/stock-locations",
      {name:"test location"})).stock_location)
    if(!stockLocation.id) note("the test stock location was not created")
    await write("post",`/admin/stock-locations/${stockLocation.id}/sales-channels`,
      {add:[salesChannel.id]})

    if(!product.id){
      // market keeps no product description and refuses handle, description and
      // shipping_profile_id beside variants, so its copy carries only the fields it stores.
      const variants=[
        {title:"Small",sku:"SHIRT-S",options:{Size:"S"},manage_inventory:false,
          prices:[{amount:1500,currency_code:"usd"}]},
        {title:"Medium",sku:"SHIRT-M",options:{Size:"M"},manage_inventory:false,
          prices:[{amount:1500,currency_code:"usd"}]}
      ]
      const body=market
        ?{title:"Medusa T-Shirt",status:"published",
          options:[{title:"Size",values:["S","M"]}],variants}
        :{title:"Medusa T-Shirt",description:"A comfortable cotton t-shirt",handle:"t-shirt",
          status:"published",shipping_profile_id:shippingProfile.id,
          options:[{title:"Size",values:["S","M"]}],variants}
      fill(product,(await write("post","/admin/products",body)).product)
      if(!product.id) note("the translated product was not published")
      // The original beforeAll fixes the variant order the cases index into.
      const byTitle=title=>(product.variants??[]).find(variant=>variant.title===title)
      fill(product,{...product,variants:[byTitle("Small"),byTitle("Medium")]})
    }

    if(!shippingOption.id){
      if(market){
        // market files an option from its own flat columns instead of a service zone, so the
        // fulfillment set, the zone and the provider link the pinned body needs are not built.
        fill(shippingOption,(await write("post","/admin/shipping-options",{
          id:"parity-ship-"+randomUUID(),name:"Test shipping option",
          country:"us",currency:"usd",amount:1000})).shipping_option)
      } else {
        const sets=(await write("post",
          `/admin/stock-locations/${stockLocation.id}/fulfillment-sets?fields=*fulfillment_sets`,
          {name:"Test",type:"test-type"})).stock_location?.fulfillment_sets
        const zone=(await write("post",
          `/admin/fulfillment-sets/${sets?.[0]?.id}/service-zones`,
          {name:"Test",geo_zones:[{type:"country",country_code:"us"}]})).fulfillment_set
        await write("post",`/admin/stock-locations/${stockLocation.id}/fulfillment-providers`,
          {add:["manual_test-provider"]})
        fill(shippingOption,(await write("post","/admin/shipping-options",{
          name:"Test shipping option",
          service_zone_id:zone?.service_zones?.[0]?.id,
          shipping_profile_id:shippingProfile.id,
          provider_id:"manual_test-provider",
          price_type:"flat",
          type:{label:"Test type",description:"Test description",code:"test-code"},
          prices:[{currency_code:"usd",amount:1000}],
          rules:[],
        })).shipping_option)
      }
      if(!shippingOption.id) note("the translated shipping option was not created")
    }

    if(!taxRate.id){
      // Upstream seeds the tree through the tax module service. Over HTTP the CA province
      // default rate is what the draft lines pick up, and market keeps one flat rate registry
      // that its list route reports without the pinned tax_region_id filter.
      if(market){
        await write("post","/admin/tax-rates",{id:"parity-tax-"+randomUUID(),
          name:"CA Default Rate",code:"CADEFAULT",country:"us",rate:5})
        fill(taxRate,((await read("/admin/tax-rates")).taxrates??[])
          .find(rate=>rate.code==="CADEFAULT"))
      } else {
        const created=(await write("post","/admin/tax-regions",
          {country_code:"us",provider_id:"tp_system"})).tax_region
        const country=created??((await read("/admin/tax-regions?country_code=us")).tax_regions??[])
          .find(entry=>!entry.parent_id)
        const province=(await write("post","/admin/tax-regions",{country_code:"us",
          province_code:"ca",parent_id:country?.id,provider_id:"tp_system"})).tax_region
        const found=province??((await read(`/admin/tax-regions?parent_id=${country?.id}`))
          .tax_regions??[]).find(entry=>entry.province_code==="ca")
        fill(taxRate,(await write("post","/admin/tax-rates",{
          tax_region_id:found?.id,name:"CA Default Rate",rate:5,code:"CADEFAULT",is_default:true
        })).tax_rate)
      }
      if(!taxRate.id) note("the CADEFAULT tax rate was not created")
    }

    // The pinned batch writes each translation once; the rows stand for the whole run because
    // no case adds or retires one.
    if(!translated&&region.id&&product.id&&shippingOption.id&&taxRate.id){
      await write("post","/admin/translations/batch",{create:[
        {reference_id:product.id,reference:"product",locale_code:"fr-FR",
          translations:{title:"T-Shirt Medusa",description:"Un t-shirt en coton confortable"}},
        {reference_id:product.id,reference:"product",locale_code:"de-DE",
          translations:{title:"Medusa T-Shirt DE",description:"Ein bequemes Baumwoll-T-Shirt"}},
        {reference_id:product.variants[0]?.id,reference:"product_variant",locale_code:"fr-FR",
          translations:{title:"Petit"}},
        {reference_id:product.variants[0]?.id,reference:"product_variant",locale_code:"de-DE",
          translations:{title:"Klein"}},
        {reference_id:product.variants[1]?.id,reference:"product_variant",locale_code:"fr-FR",
          translations:{title:"Moyen"}},
        {reference_id:product.variants[1]?.id,reference:"product_variant",locale_code:"de-DE",
          translations:{title:"Mittel"}},
        {reference_id:shippingOption.id,reference:"shipping_option",locale_code:"fr-FR",
          translations:{name:"Option d'expédition de test"}},
        {reference_id:shippingOption.id,reference:"shipping_option",locale_code:"de-DE",
          translations:{name:"Test-Versandoption"}},
        {reference_id:taxRate.id,reference:"tax_rate",locale_code:"fr-FR",
          translations:{name:"Taux par défaut CA"}},
        {reference_id:taxRate.id,reference:"tax_rate",locale_code:"de-DE",
          translations:{name:"CA Standardsteuersatz"}},
      ]})
      translated=true
    } else if(!translated) note("the translation batch needs records the servers refused")
  }

  // Upstream rewinds to its snapshot before every case, which retires the draft order each
  // case opened. The graph above is read-only for the cases, so only the drafts are removed.
  api.interceptors.response.use(response=>{
    if(response.config.method==="post"&&response.config.url==="/admin/draft-orders"){
      const id=response.data.draft_order?.id
      if(id) drafts.push(id)
    }
    return response
  })
  const clear=async()=>{
    while(drafts.length) await api.delete("/admin/draft-orders/"+drafts.shift(),adminHeaders)
      .catch(()=>{})
  }

  describe(name+" Admin Draft Order Translation API",()=>{
    beforeEach(async t=>{
      await clear()
      await seed(message=>t.diagnostic(message))
    })
    after(clear)
    cases({api,adminHeaders,region,salesChannel,product,shippingOption})
  })
}
