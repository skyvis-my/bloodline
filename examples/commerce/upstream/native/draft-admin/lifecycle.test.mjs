import {describe,beforeEach,after} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./lifecycle-cases.mjs"

// Market only, like the rest of native/: directories()[0] is the Axios client at MARKET_BASE with
// the demo admin bearer. Run from the staged copy that examples/commerce/run.sh builds:
//
//   node --test --test-concurrency=1 native/draft-admin/lifecycle.test.mjs
//
// Two divergences are recorded instead of papered over, because fixing them means editing files
// this slice does not own:
//   1. Tax units. Market stores tax_rates.rate in basis points and answers draft and order reads
//      with the stored value, while upstream's tax module returns a percent (2, 5). The two tax
//      cases therefore fail on scale, not on behaviour, until the adapter rescales them the way
//      native/pricing/tax-rate-read.test.mjs does for the tax-rate routes.
//   2. One shipping method per edit. shop.draft_ship_action refuses a second method and
//      shop.api_draft_convert reads shipping_methods[0].amount only, so the multiple-method case
//      cannot pass whatever the seed does. See handoff patch D-2.
const [{api,name,adminHeaders}] = directories()
const FLAT_PROVIDER="manual_test-provider"
const BPS=100

const GROUPS=new Map([
  ["should use the secret key linked user to set created_by","core"],
  ["should recompute tax lines when the shipping address changes and carry the current jurisdiction's tax into the converted order","taxed"],
  ["should create reservations on draft order to order conversion","stocked"],
  ["should ensure that the shipping method is removed from the order and tax lines are updated with multiple shipping methods","shipped"],
  ["should convert a draft order with an out-of-stock item added with allow_backorder","backorder"],
])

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
let taxSeeded=false

const read=async route=>(await api.get(route,adminHeaders).catch(()=>({data:{}}))).data
const write=async(method,route,body)=>(await api[method](route,body,adminHeaders)
  .catch(()=>({data:{}}))).data
const fill=(target,value)=>{
  for(const key of Object.keys(target)) delete target[key]
  return Object.assign(target,value??{})
}

// The secret-key case compares order_changes[0].created_by with a bare id string, so it is resolved
// once here rather than in a hook: the bearer->user mapping never changes for the demo admin.
const adminId=(await read("/admin/users")).users?.[0]?.id

async function graph(){
  if(!region.id){
    const listed=(await read("/admin/regions")).regions??[]
    fill(region,(await write("post","/admin/regions",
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
  if(!shippingOption.id) fill(shippingOption,(await write("post","/admin/shipping-options",
    {id:"parity-light-"+randomUUID(),name:"Test shipping option",country:"us",
      currency:"usd",amount:5})).shipping_option)
  if(!shippingOptionHeavy.id) fill(shippingOptionHeavy,(await write("post","/admin/shipping-options",
    {id:"parity-heavy-"+randomUUID(),name:"Test heavy shipping option",country:"us",
      currency:"usd",amount:10})).shipping_option)
}

// Upstream files this ladder through the tax module container in beforeAll; Admin HTTP is the only
// door this harness has. Rates are basis points here, so the seeded numbers are the pinned percents
// scaled, and the pinned bodies still read the upstream scale.
async function taxes(){
  if(taxSeeded) return
  taxSeeded=true
  const area=(await write("post","/admin/tax-regions",
    {id:"parity-us-"+randomUUID(),country_code:"US",provider_id:"tp_system"})).tax_region
  if(!area?.id) return
  for(const [code,percent] of [["US_DEF",2],["CADEFAULT",5]]){
    await write("post","/admin/tax-rates",{id:"parity-tr-"+code,code,
      name:code==="US_DEF"?"US Default Rate":"CA Default Rate",
      rate:percent*BPS,tax_region_id:area.id,is_default:true,is_combinable:false,
      metadata:{province_code:code==="CADEFAULT"?"CA":null}})
  }
}

// The Shirt graph the conversion, reservation and shipping blocks share: two inventory items with
// ten units each at the test location, published variants at 10 usd.
async function shirt({stock=true,manage=true}={}){
  if(stock&&!inventoryItemLarge.id){
    fill(inventoryItemLarge,(await write("post","/admin/inventory-items",{sku:"shirt-large"}))
      .inventory_item)
    fill(inventoryItemMedium,(await write("post","/admin/inventory-items",{sku:"shirt-medium"}))
      .inventory_item)
    for(const item of [inventoryItemLarge,inventoryItemMedium]){
      if(!item.id) continue
      await write("post",`/admin/inventory-items/${item.id}/location-levels`,
        {location_id:stockLocation.id,stocked_quantity:10})
    }
  }
  const variants=[
    {title:"L shirt",options:{size:"large"},manage_inventory:manage,
      inventory_items:stock&&inventoryItemLarge.id
        ?[{inventory_item_id:inventoryItemLarge.id,required_quantity:1}]:undefined,
      prices:[{currency_code:"usd",amount:10}]},
    {title:"M shirt",options:{size:"medium"},manage_inventory:manage,
      inventory_items:stock&&inventoryItemMedium.id
        ?[{inventory_item_id:inventoryItemMedium.id,required_quantity:1}]:undefined,
      prices:[{currency_code:"usd",amount:10}]},
  ]
  fill(product,(await write("post","/admin/products",{title:"Shirt "+randomUUID(),
    status:"published",shipping_profile_id:lightProfile.id,
    options:[{title:"size",values:["large","medium"]}],variants})).product)
  fill(product,{...product,variants:["L shirt","M shirt"].map((title)=>
    (product.variants??[]).find((variant)=>variant.title===title))})
}

// The backorder case needs a variant with nothing in stock, so the hold has to be taken up.
async function outOfStock(){
  await shirt({stock:true})
  for(const item of [inventoryItemLarge,inventoryItemMedium]){
    if(!item.id) continue
    await write("post",`/admin/inventory-items/${item.id}/location-levels`,
      {location_id:stockLocation.id,stocked_quantity:0})
  }
}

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

// The shipping block opened an edit, filed one variant line and both flat methods, then left the
// edit open, so its case starts from a draft that already carries two methods to act on.
async function shipped(){
  await write("post",`/admin/draft-orders/${testDraftOrder.id}/edit`,{})
  await write("post",`/admin/draft-orders/${testDraftOrder.id}/edit/items`,
    {items:[{variant_id:product.variants?.[0]?.id,quantity:1}]})
  await write("post",`/admin/draft-orders/${testDraftOrder.id}/edit/shipping-methods`,
    {shipping_option_id:shippingOption.id})
  await write("post",`/admin/draft-orders/${testDraftOrder.id}/edit/shipping-methods`,
    {shipping_option_id:shippingOptionHeavy.id})
  fill(edit,(await write("post",`/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,{}))
    .draft_order_preview)
}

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

describe("native Admin draft order lifecycle",()=>{
  beforeEach(async t=>{
    const note=message=>t.diagnostic(message)
    const group=GROUPS.get(t.name)
    assert.ok(group,"no pinned beforeEach for "+t.name)
    await clear()
    await graph()
    if(group==="taxed") await taxes()
    if(group==="stocked"||group==="shipped") await shirt()
    if(group==="backorder") await outOfStock()
    if(group==="taxed") await shirt({stock:false,manage:false})
    await draft()
    if(!testDraftOrder.id) note("the draft order was not created")
    if(!region.id) note("no USD region was readable")
    if(group!=="core"&&!product.variants?.length) note("the shirt was not published")
    if(!adminId) note("no admin user id was readable for the created_by comparison")
    if(group==="taxed"&&!taxSeeded) note("the US tax ladder was not filed")
    if(group==="shipped"){
      if(!shippingOptionHeavy.id) note("the heavy shipping option was not created")
      await shipped()
    }
  })
  after(clear)
  cases({api,name,adminHeaders,region,salesChannel,testDraftOrder,product,
    inventoryItemLarge,inventoryItemMedium,shippingOption,shippingOptionHeavy,edit,
    userId:adminId})
})
