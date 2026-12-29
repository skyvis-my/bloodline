import {describe,beforeEach,after} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const FLAT_PROVIDER="manual_test-provider"
// The pinned suite files its graph once in beforeAll and then rewrites the draft, the product
// and the open edit in three different beforeEach blocks. Nothing here rewinds a snapshot, so
// every case is pinned to the block it was declared in and the records that block rebuilt are
// filed again before the case runs.
const GROUPS=new Map([
  ["should get a list of draft orders","core"],
  ["should create a draft order","core"],
  ["should create a draft order without an email or customer_id","core"],
  ["should get a draft order","core"],
  ["should update a draft order","core"],
  ["should delete a draft order","core"],
  ["should convert a draft order to an order","convert"],
  ["should convert a draft order with a custom item (without variant_id) to an order","convert"],
  ["should convert a draft order with both variant items and custom items to an order","convert"],
  ["should delete a shipping method from the draft order","shipping"],
  ["should mark an existing shipping method as custom amount when updated with a custom_amount","shipping"],
  ["should save metadata and description when adding a shipping method","shipping"],
])

for(const {api,name,adminHeaders} of directories()){
  const market=name==="market"
  const region={}
  const salesChannel={}
  const stockLocation={}
  const lightProfile={}
  const heavyProfile={}
  const fulfillmentSet={}
  const shippingOption={}
  const shippingOptionHeavy={}
  const inventoryItemLarge={}
  const inventoryItemMedium={}
  const product={}
  const testDraftOrder={}
  const edit={}
  const drafts=[]

  const read=async route=>(await api.get(route,adminHeaders).catch(()=>({data:{}}))).data
  const write=async(method,route,body)=>(await api[method](route,body,adminHeaders)
    .catch(()=>({data:{}}))).data
  const fill=(target,value)=>{
    for(const key of Object.keys(target)) delete target[key]
    return Object.assign(target,value??{})
  }

  // The pinned graph is built once and reused: Medusa refuses a second region for the US once a
  // candidate ahead of this one has filed one, and Market keeps a single store region whose id is
  // reg_<country> instead of minting the pinned copy. A refused create falls back to what the
  // server already reports, and the case that needed it names the gap itself.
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
      {name:"test"})).sales_channel)
    if(!stockLocation.id) fill(stockLocation,(await write("post","/admin/stock-locations",
      {name:"test location"})).stock_location)
    if(!lightProfile.id) fill(lightProfile,(await write("post","/admin/shipping-profiles",
      {name:"test shipping profile",type:"default"})).shipping_profile)
    if(!heavyProfile.id) fill(heavyProfile,(await write("post","/admin/shipping-profiles",
      {name:"test shipping profile heavy",type:"heavy"})).shipping_profile)
    if(!fulfillmentSet.id){
      const sets=(await write("post",`/admin/stock-locations/${stockLocation.id}/fulfillment-sets`+
        "?fields=*fulfillment_sets",{name:`Test-${lightProfile.id}`,type:"test-type"}))
        .stock_location?.fulfillment_sets
      fill(fulfillmentSet,(await write("post",`/admin/fulfillment-sets/${sets?.[0]?.id}/service-zones`,
        {name:`Test-${lightProfile.id}`,geo_zones:[{type:"country",country_code:"us"}]})).fulfillment_set)
    }
    await write("post",`/admin/stock-locations/${stockLocation.id}/fulfillment-providers`,
      {add:[FLAT_PROVIDER]})
    await write("post",`/admin/stock-locations/${stockLocation.id}/sales-channels`,
      {add:[salesChannel.id]})
    if(!shippingOption.id){
      // Market files an option from its own flat columns rather than a service zone, so the zone,
      // the set and the provider link the pinned body needs are only built for Medusa.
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
    if(!shippingOptionHeavy.id){
      fill(shippingOptionHeavy,(await write("post","/admin/shipping-options",market
        ?{id:"parity-ship-"+randomUUID(),name:"Test heavy shipping option",country:"us",
          currency:"usd",amount:10}
        :{name:`Test heavy shipping option ${fulfillmentSet.id}`,
          service_zone_id:fulfillmentSet.service_zones?.[0]?.id,
          shipping_profile_id:heavyProfile.id,
          provider_id:FLAT_PROVIDER,
          price_type:"flat",
          type:{label:"Test type",description:"Test description",code:"test-code"},
          prices:[{currency_code:"usd",amount:10}],
          rules:[],
        })).shipping_option)
    }
    if(!product.id){
      fill(inventoryItemLarge,(await write("post","/admin/inventory-items",{sku:"shirt-large"}))
        .inventory_item)
      fill(inventoryItemMedium,(await write("post","/admin/inventory-items",{sku:"shirt-medium"}))
        .inventory_item)
      for(const item of [inventoryItemLarge,inventoryItemMedium]){
        if(!item.id) continue
        await write("post",`/admin/inventory-items/${item.id}/location-levels`,
          {location_id:stockLocation.id,stocked_quantity:10})
      }
      const variants=[
        {title:"L shirt",options:{size:"large"},manage_inventory:true,
          inventory_items:[{inventory_item_id:inventoryItemLarge.id,required_quantity:1}],
          prices:[{currency_code:"usd",amount:10}]},
        {title:"M shirt",options:{size:"medium"},manage_inventory:true,
          inventory_items:[{inventory_item_id:inventoryItemMedium.id,required_quantity:1}],
          prices:[{currency_code:"usd",amount:10}]},
      ]
      // Market refuses a shipping profile beside variants, so the profile link is Medusa only. The
      // two blocks that rebuilt a shirt each kept its own copy upstream; one is filed here because
      // the cases reach the variant by title and never by product id.
      fill(product,(await write("post","/admin/products",market
        ?{title:"Shirt",status:"published",options:[{title:"size",values:["large","medium"]}],variants}
        :{title:"Shirt",status:"published",shipping_profile_id:lightProfile.id,
          options:[{title:"size",values:["large","medium"]}],variants})).product)
      fill(product,{...product,variants:["L shirt","M shirt"].map((title)=>
        (product.variants??[]).find((variant)=>variant.title===title))})
    }
  }

  // The pinned beforeAll draft is the record the cases act on, so a fresh one is filed for every
  // case. Market keeps sales_channel_id in its accepted body but has no channel create to point it
  // at, so the member is simply absent there.
  async function draft(){
    fill(testDraftOrder,(await write("post","/admin/draft-orders",{
      email:"test@test.com",
      region_id:region.id,
      sales_channel_id:salesChannel.id,
      shipping_address:{
        address_1:"123 Main St",
        city:"Anytown",
        country_code:"US",
        postal_code:"12345",
        first_name:"John",
      },
    })).draft_order)
  }

  // The shipping block opened an edit, filed one variant line and the flat method, then confirmed
  // it, so its cases start from a draft that already carries a shipping method to act on.
  async function shipped(){
    await write("post",`/admin/draft-orders/${testDraftOrder.id}/edit`,{})
    await write("post",`/admin/draft-orders/${testDraftOrder.id}/edit/items`,
      {items:[{variant_id:product.variants?.[0]?.id,quantity:1}]})
    await write("post",`/admin/draft-orders/${testDraftOrder.id}/edit/shipping-methods`,
      {shipping_option_id:shippingOption.id})
    fill(edit,(await write("post",`/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,{}))
      .draft_order_preview)
  }

  // Upstream rewinds to its snapshot before every case, which retires the drafts the cases created.
  // Only the drafts are removed here, and a draft that already converted cannot be deleted on
  // either server, so the list case is the first one in the suite.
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

  describe(name+" Admin draft order",()=>{
    beforeEach(async t=>{
      const note=message=>t.diagnostic(message)
      const group=GROUPS.get(t.name)
      assert.ok(group,"no pinned beforeEach for "+t.name)
      await clear()
      await graph()
      await draft()
      if(!testDraftOrder.id) note("the pinned draft order was not created")
      if(!region.id) note("no USD region was readable")
      if(group==="shipping"){
        if(!product.variants?.[0]?.id) note("the shirt variant was not published")
        if(!shippingOption.id) note("the flat shipping option was not created")
        await shipped()
      }
    })
    after(clear)
    cases({api,adminHeaders,region,testDraftOrder,product,inventoryItemLarge,
      shippingOptionHeavy,edit})
  })
}
