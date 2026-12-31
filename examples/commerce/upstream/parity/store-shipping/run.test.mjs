import {before,describe} from "node:test"
import {randomUUID} from "node:crypto"
import {flatCases} from "./cases.mjs"
import {pickupCases} from "./pickup.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for (const {api,name,adminHeaders} of directories().filter(subject => process.env.COMMERCE_SUBJECT !== "native" || subject.name === "market")) describe(name+" Store shipping options",()=>{
  const market=name==="market"
  const suffix=randomUUID().slice(0,8)
  const post=async(path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data
  const region={}
  const regionTwo={}

  async function createRegion(country,currency_code,is_tax_inclusive=false){
    const name=country.toUpperCase()+" shipping "+suffix
    try {
      return (await post("regions",{name,currency_code,countries:[country],is_tax_inclusive})).region
    } catch (error) {
      if (![400,409].includes(error.response?.status)) throw error
      const {data}=await api.get("/admin/regions",adminHeaders)
      const existing=data.regions.find(row=>row.currency_code===currency_code
        && row.countries?.some(entry=>entry.iso_2===country))
      if (!existing || is_tax_inclusive) throw error
      return existing
    }
  }

  before(async()=>{
    Object.assign(region,await createRegion("us","usd"))
    Object.assign(regionTwo,await createRegion("dk","dkk",true))
  })

  async function storefront(kind,fix){
    const label=kind+" shipping "+suffix
    const channel=await post("sales-channels",{name:label,description:"Shipping option fixture"})
    Object.assign(fix.salesChannel,channel.sales_channel??channel.channel)
    const key=(await post("api-keys",{title:label,type:"publishable"})).api_key
    await post(`api-keys/${key.id}/sales-channels`,{add:[fix.salesChannel.id]})
    fix.storeHeaders.headers["x-publishable-api-key"]=market?key.id:key.token
    return (await post("shipping-profiles",{name:label,type:"default"})).shipping_profile
  }

  async function location(profile,salesChannel,kind,optionName,prices){
    const depot=(await post("stock-locations",{name:optionName+" "+suffix,address:{country_code:"us",address_1:"1 Market St"}})).stock_location
    await post(`stock-locations/${depot.id}/sales-channels`,{add:[salesChannel.id]})
    const attached=(await post(`stock-locations/${depot.id}/fulfillment-sets?fields=*fulfillment_sets`,
      {name:optionName+" "+suffix,type:kind})).stock_location.fulfillment_sets[0]
    const zone=(await post(`fulfillment-sets/${attached.id}/service-zones`,{
      name:optionName+" zone "+suffix,
      geo_zones:[{type:"country",country_code:"us"},{type:"country",country_code:"dk"}],
    })).fulfillment_set.service_zones[0]
    // Both servers ship with the manual provider. This suite exercises its flat prices.
    await post(`stock-locations/${depot.id}/fulfillment-providers`,{add:["manual_manual"]})
    const option=(await post("shipping-options",{
      name:optionName,service_zone_id:zone.id,shipping_profile_id:profile.id,
      provider_id:"manual_manual",price_type:"flat",prices,rules:[],
      type:{label:"Standard",code:"shipping-"+zone.id,description:"Flat rate shipping"},
    })).shipping_option
    return {depot,option}
  }

  async function createProduct(profile,salesChannel,title,inventoryItem){
    const {product}=await post("products",{
      title,status:"published",shipping_profile_id:profile.id,sales_channels:[{id:salesChannel.id}],
      options:[{title:"size",values:["large","small"]},{title:"color",values:["green"]}],
      variants:[{
        title:"Test variant",manage_inventory:!!inventoryItem,
        ...(inventoryItem?{inventory_items:[{inventory_item_id:inventoryItem.id,required_quantity:1}]}:{}),
        prices:[{currency_code:"usd",amount:100},{currency_code:"dkk",amount:100}],
        options:{size:"large",color:"green"},
      }],
    })
    return product
  }

  const fixture=()=>({api,storeHeaders:{headers:market?{Authorization:"Bearer alice"}:{}},
    region,regionTwo,salesChannel:{},product:{}})

  describe("regional flat rates",()=>{
    const fix={...fixture(),shippingOption:{}}
    before(async()=>{
      const profile=await storefront("Flat",fix)
      Object.assign(fix.product,await createProduct(profile,fix.salesChannel,"Flat shipping product "+suffix))
      const {option}=await location(profile,fix.salesChannel,"shipping","Test shipping option",[
        {currency_code:"usd",amount:1000},{region_id:region.id,amount:1100},
        {region_id:region.id,amount:0,rules:[{operator:"gt",attribute:"item_total",value:2000}]},
        {region_id:regionTwo.id,amount:500},
      ])
      Object.assign(fix.shippingOption,option)
    })
    flatCases(fix)
  })

  describe("pickup location inventory",()=>{
    const fix={...fixture(),shippingOption1:{},shippingOption2:{},shippingOption3:{}}
    before(async()=>{
      const profile=await storefront("Pickup",fix)
      const item=(await post("inventory-items",{sku:"shipping-"+suffix})).inventory_item
      for (const [index,quantity] of [[1,10],[2,5],[3,0]]){
        const {depot,option}=await location(profile,fix.salesChannel,"pickup","Pickup option "+index,
          [{currency_code:"usd",amount:0},{region_id:region.id,amount:0}])
        Object.assign(fix["shippingOption"+index],option)
        if (quantity) await post(`inventory-items/${item.id}/location-levels`,
          {location_id:depot.id,stocked_quantity:quantity})
      }
      Object.assign(fix.product,await createProduct(profile,fix.salesChannel,"Pickup product "+suffix,item))
    })
    pickupCases(fix)
  })
})
