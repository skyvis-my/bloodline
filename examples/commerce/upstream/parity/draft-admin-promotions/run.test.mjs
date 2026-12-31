import {describe,beforeEach,after} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const FLAT_PROVIDER="manual_test-provider"

// The pinned suite declares product, promotion and the tag trio in the describe that owns each
// block and rebuilds all of them in its beforeEach, then rewinds to a snapshot before the next
// case. Nothing here rewinds anything, so every case is pinned to the block that created its
// fixtures and those records are filed again before the case runs.
const GROUPS=new Map([
  ["should recompute adjustments when adding items after promotions","recompute"],
  ["should apply and remove shipping method adjustments for a shipping promotion","shipping"],
  ["should apply an eligible automatic item promotion when items are added and updated without a linked promotion","automatic"],
  ["should apply an eligible automatic shipping promotion when a shipping method is added without a linked promotion","automatic"],
  ["should apply the promotion only to items matching the product tag rule","tags"],
])

for(const {api,name,adminHeaders} of directories()){
  const market=name==="market"
  const region={}
  const salesChannel={}
  const stockLocation={}
  const lightProfile={}
  const fulfillmentSet={}
  const shippingOption={}
  const testDraftOrder={}
  const product={}
  const promotion={}
  const tag={}
  const taggedVariant={}
  const untaggedVariant={}
  const drafts=[]

  const read=async route=>(await api.get(route,adminHeaders).catch(()=>({data:{}}))).data
  const write=async(method,route,body)=>(await api[method](route,body,adminHeaders)
    .catch(()=>({data:{}}))).data
  const fill=(target,value)=>{
    for(const key of Object.keys(target)) delete target[key]
    return Object.assign(target,value??{})
  }

  // The graph is built once and reused: Medusa refuses a second US region once a candidate ahead of
  // this one filed one, and Market keeps a single store region whose id is reg_<country>. A refused
  // create falls back to what the server already reports and the case that needed it names the gap.
  async function graph(){
    if(!region.id){
      const listed=(await read("/admin/regions")).regions??[]
      fill(region,market
        ?listed[0]
        :(await write("post","/admin/regions",
          {name:"USA",currency_code:"usd",countries:["US"]})).region
          ??listed.find(({currency_code:code})=>code==="usd"))
    }
    if(!salesChannel.id) fill(salesChannel,(await write("post","/admin/sales-channels",
      {name:"promo-channel"})).sales_channel)
    if(!stockLocation.id) fill(stockLocation,(await write("post","/admin/stock-locations",
      {name:"promo location"})).stock_location)
    if(!lightProfile.id) fill(lightProfile,(await write("post","/admin/shipping-profiles",
      {name:"promo shipping profile",type:"default"})).shipping_profile)
    if(!fulfillmentSet.id){
      const sets=(await write("post",`/admin/stock-locations/${stockLocation.id}/fulfillment-sets`+
        "?fields=*fulfillment_sets",{name:`Promo-${lightProfile.id}`,type:"test-type"}))
        .stock_location?.fulfillment_sets
      fill(fulfillmentSet,(await write("post",`/admin/fulfillment-sets/${sets?.[0]?.id}/service-zones`,
        {name:`Promo-${lightProfile.id}`,geo_zones:[{type:"country",country_code:"us"}]})).fulfillment_set)
    }
    await write("post",`/admin/stock-locations/${stockLocation.id}/fulfillment-providers`,
      {add:[FLAT_PROVIDER]})
    await write("post",`/admin/stock-locations/${stockLocation.id}/sales-channels`,
      {add:[salesChannel.id]})
    if(!shippingOption.id){
      // Market files an option from its own flat columns rather than a service zone, so the zone,
      // the set and the provider link the pinned body needs are only built for Medusa. The pinned
      // bodies expect the flat method to price at 5 usd.
      fill(shippingOption,(await write("post","/admin/shipping-options",market
        ?{id:"parity-ship-"+randomUUID(),name:"Test shipping option",country:"us",
          currency:"usd",amount:5}
        :{name:`Test shipping option ${fulfillmentSet.id}`,
          service_zone_id:fulfillmentSet.service_zones?.[0]?.id,
          shipping_profile_id:lightProfile.id,
          provider_id:FLAT_PROVIDER,
          price_type:"flat",
          type:{label:"Test type",description:"Test description",code:"test-code"},
          prices:[{currency_code:"usd",amount:5}],
          rules:[],
        })).shipping_option)
    }
  }

  const variants=(title,prices,values)=>({title,status:"published",
    sales_channels:salesChannel.id?[{id:salesChannel.id}]:undefined,
    options:[{title:"size",values}],
    variants:prices.map((amount,index)=>({title:values[index],options:{size:values[index]},
      manage_inventory:false,prices:[{currency_code:"usd",amount}]}))})

  async function draft(){
    fill(testDraftOrder,(await write("post","/admin/draft-orders",{
      email:"test@test.com",
      region_id:region.id,
      sales_channel_id:salesChannel.id,
      shipping_address:{
        address_1:"123 Main St",city:"Anytown",country_code:"US",
        postal_code:"12345",first_name:"John",
      },
    })).draft_order)
  }

  // Upstream blocks "with recompute adjustments" (1070) and the shipping block (1226).
  async function recompute(){
    fill(product,(await write("post","/admin/products",
      variants("Promo product",[1000,1000],["large","small"]))).product)
    fill(promotion,(await write("post","/admin/promotions",{
      code:"recompute-test",type:"standard",status:"active",is_automatic:false,
      is_tax_inclusive:true,
      application_method:{type:"fixed",target_type:"items",allocation:"each",
        currency_code:"usd",value:100,max_quantity:5},
    })).promotion)
  }

  async function shipping(){
    fill(product,(await write("post","/admin/products",
      variants("Shipping promo product",[10],["large"]))).product)
    fill(promotion,(await write("post","/admin/promotions",{
      code:"FREE-SHIPPING-"+randomUUID(),type:"standard",status:"active",is_automatic:false,
      application_method:{type:"percentage",target_type:"shipping_methods",allocation:"each",
        currency_code:"usd",value:100,max_quantity:1},
    })).promotion)
  }

  // The automatic blocks create their own promotion inside the case, so only the product is filed.
  async function automatic(){
    fill(product,(await write("post","/admin/products",
      variants("Automatic promo product",[1000],["large"]))).product)
  }

  async function tags(){
    fill(tag,(await write("post","/admin/product-tags",{value:"promo-tag"})).product_tag)
    const tagged=await write("post","/admin/products",{...variants("Tagged Shirt",[10],["default"]),
      tags:tag.id?[{id:tag.id}]:undefined})
    const untagged=await write("post","/admin/products",variants("Untagged Shirt",[10],["default"]))
    fill(taggedVariant,tagged.product?.variants?.[0])
    fill(untaggedVariant,untagged.product?.variants?.[0])
    fill(promotion,(await write("post","/admin/promotions",{
      code:"TAG_ONLY_PROMO",type:"standard",status:"active",
      application_method:{type:"fixed",target_type:"items",allocation:"each",value:5,
        currency_code:"usd",max_quantity:1,
        target_rules:[{attribute:"items.product.tags.id",operator:"in",values:[tag.id]}]},
    })).promotion)
  }

  const FIXTURES={recompute,shipping,automatic,tags}

  // Upstream rewinds to its snapshot before every case. Only the drafts created here are removed;
  // a draft that already converted cannot be deleted on either server.
  api.interceptors.response.use((response)=>{
    if(response.config.method==="post"&&response.config.url==="/admin/draft-orders"){
      const id=response.data?.draft_order?.id
      if(id) drafts.push(id)
    }
    return response
  })
  const clear=async()=>{
    while(drafts.length) await api.delete("/admin/draft-orders/"+drafts.shift(),adminHeaders)
      .catch(()=>{})
  }

  describe(name+" Admin draft promotions",()=>{
    beforeEach(async t=>{
      const note=message=>t.diagnostic(message)
      const group=GROUPS.get(t.name)
      assert.ok(group,"no pinned beforeEach for "+t.name)
      await clear()
      await graph()
      await draft()
      await FIXTURES[group]()
      if(!testDraftOrder.id) note("the pinned draft order was not created")
      if(!region.id) note("no USD region was readable")
      if(!product.variants?.length) note("the promo product was not published")
      if(!shippingOption.id) note("the flat shipping option was not created")
      if(group!=="automatic"&&!promotion.id) note("the promotion was not created")
      if(!["recompute","tags"].includes(group)) return
      if(group==="tags"&&!tag.id) note("the product tag was not created")
    })
    after(clear)
    cases({api,adminHeaders,testDraftOrder,product,promotion,tag,taggedVariant,
      untaggedVariant,shippingOption})
  })
}
