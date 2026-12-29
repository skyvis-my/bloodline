import {describe} from "node:test"
import {readFileSync} from "node:fs"
import ranges from "./ranges.json" with {type:"json"}
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const applicationMethod = {type:"fixed",target_type:"items",allocation:"across",value:100,currency_code:"usd"}

for (const {api,name,adminHeaders} of directories()) {
  const market = name==="market"
  const fixture = JSON.parse(readFileSync(process.env.FIXTURE,"utf8"))
  const promotion={},campaign={},campaignPromotion={}
  const admin=async(path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data
  let product,region,salesChannel,shippingOption,storeHeaders

  // The original beforeAll builds a storefront the limit tests order against.
  if (market) {
    // Market keeps a store channel in the seed and prices a shipping option by
    // country and currency instead of by fulfillment set, service zone and
    // shipping profile.
    salesChannel = {id:"retail"}
    storeHeaders = {headers:{Authorization:"Bearer alice"}}
    region = (await admin("regions",{name:"Test Region",currency_code:"usd"})).region
    await admin("regions/"+region.id,{payment_providers:["pp_system_default"]})
    shippingOption = (await admin("shipping-options",
      {id:"parity-promotion-limit",name:"Standard",country:"us",currency:"usd",amount:1000})).shipping_option
    product = (await admin("products",{title:"Medusa T-Shirt",status:"published",
      sales_channels:[{id:salesChannel.id}],options:[{title:"Size",values:["S"]}],
      variants:[{title:"S",sku:"SHIRT-S-BLACK",options:{Size:"S"},manage_inventory:false,
        prices:[{currency_code:"usd",amount:1500}]}]})).product
  } else {
    const shippingProfile = fixture.profile ? {id:fixture.profile}
      : (await admin("shipping-profiles",{name:"default",type:"default"})).shipping_profile
    const stockLocation = (await admin("stock-locations",{name:"test location"})).stock_location
    const sets = (await api.post(
      `/admin/stock-locations/${stockLocation.id}/fulfillment-sets?fields=*fulfillment_sets`,
      {name:"Test-inventory",type:"test-type"},adminHeaders)).data.stock_location.fulfillment_sets
    const fulfillmentSet = (await admin(`fulfillment-sets/${sets[0].id}/service-zones`,
      {name:"Test-inventory",geo_zones:[{type:"country",country_code:"US"}]})).fulfillment_set
    // The disposable server ships the manual provider the seed registered, not
    // the test provider name the original file used.
    await admin(`stock-locations/${stockLocation.id}/fulfillment-providers`,{add:["manual_manual"]})
    salesChannel = (await admin("sales-channels",{name:"Test Sales Channel"})).sales_channel
    // A cart needs its own channel on the location, or the option below stays
    // unavailable to the store.
    await admin(`stock-locations/${stockLocation.id}/sales-channels`,{add:[salesChannel.id]})
    const zone = fulfillmentSet.service_zones.find((row) => row.name==="Test-inventory")
      ?? fulfillmentSet.service_zones[0]
    shippingOption = (await admin("shipping-options",{
      name:"Test shipping option "+zone.id,service_zone_id:zone.id,
      shipping_profile_id:shippingProfile.id,provider_id:"manual_manual",price_type:"flat",
      type:{label:"Test type",description:"Test description",code:"test-code"},
      prices:[{currency_code:"usd",amount:1000}],rules:[]})).shipping_option
    product = (await admin("products",{title:"Medusa T-Shirt",handle:"t-shirt",status:"published",
      shipping_profile_id:shippingProfile.id,sales_channels:[{id:salesChannel.id}],
      options:[{title:"Size",values:["S"]}],
      variants:[{title:"S",sku:"SHIRT-S-BLACK",options:{Size:"S"},manage_inventory:false,
        prices:[{amount:1500,currency_code:"usd"}]}]})).product
    region = (await admin("regions",{payment_providers:["pp_system_default"],
      name:"Test Region",currency_code:"usd",countries:["us"]})).region
    const publishableKey = (await admin("api-keys",
      {title:"promotion limit store",type:"publishable"})).api_key
    await admin(`api-keys/${publishableKey.id}/sales-channels`,{add:[salesChannel.id]})
    storeHeaders = {headers:{"x-publishable-api-key":publishableKey.token}}
  }

  // Market files a promotion as a price rule keyed by its code and carries no
  // limit or used column, so the nearest record it accepts is filed and the
  // case then fails on the original assertion.
  async function seeded(code,limit,extra) {
    return (await admin("promotions",market
      ? {id:code,rate_bps:0,minimum:0,cap:0,active:true}
      : {code,type:"standard",status:"active",limit,application_method:{...applicationMethod},...extra})).promotion
  }

  // The original snapshots the database before every test. Separate codes per
  // test replay each group's beforeEach without deleting the orders earlier
  // tests completed.
  async function prepare(ordinal) {
    const [,line] = ranges[ordinal]
    if (line <= 231) {
      // This group files fixed codes, so clear them for a repeated run.
      for (const code of ["LIMITED_PROMO","UNLIMITED_PROMO","AUTO_PROMO"]) {
        const {data} = await api.get("/admin/promotions?code="+code,adminHeaders).catch(()=>({data:{}}))
        for (const row of data.promotions??[])
          await api.delete("/admin/promotions/"+row.id,adminHeaders).catch(()=>{})
      }
      return
    }
    if (line <= 348) {
      Object.assign(promotion,await seeded("TEST_LIMIT_"+ordinal,3))
      return
    }
    if (line <= 619) {
      Object.assign(promotion,await seeded("LIMIT_2_"+ordinal,2))
      return
    }
    if (line <= 781) {
      Object.assign(promotion,await seeded("UPDATE_LIMIT_"+ordinal,10))
      return
    }
    Object.assign(campaign,(await admin("campaigns",{name:"Test Campaign",
      campaign_identifier:"test-campaign-"+ordinal,budget:{type:"usage",limit:3}})).campaign)
    Object.assign(campaignPromotion,await seeded("CAMPAIGN_LIMIT_"+ordinal,2,{campaign_id:campaign.id}))
  }

  describe(name+" Admin Promotions API - Promotion Limits",() => {
    cases({api,adminHeaders,storeHeaders,promotion,product,region,salesChannel,
      shippingOption,campaign,campaignPromotion,prepare})
  })
}
