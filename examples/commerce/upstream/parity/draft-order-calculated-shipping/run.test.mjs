import {describe,beforeEach} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The pinned suite relies on the two fulfillment providers that integration-tests/http/medusa-config.js
// registers. Resolved ids are "<identifier>_<id>" and the calculated provider returns
// sum(item quantities) * 1.5. start-medusa.sh only installs them under MARKET_SHIPPING_SUITE=1,
// and Market keeps its own grant rows in upstream/locations/providers.sql.
const CALCULATED_PROVIDER_ID = "manual-calculated_test-provider-calculated"
const FLAT_PROVIDER_ID = "manual_test-provider"
const PRICE_PER_ITEM = 1.5
const ProductStatus = {PUBLISHED: "published"}

for(const {api,name,adminHeaders} of directories()){
  const market=name==="market"
  const region={}
  const salesChannel={}
  const stockLocation={}
  const shippingProfile={}
  const fulfillmentSet={}
  const flatShippingOption={}
  const calculatedShippingOption={}
  const product={}
  const testDraftOrder={}

  const write=async(method,route,body)=>(await api[method](route,body,adminHeaders)
    .catch(()=>({data:{}}))).data
  const read=async route=>(await api.get(route,adminHeaders).catch(()=>({data:{}}))).data
  const fill=(target,value)=>{
    for(const key of Object.keys(target)) delete target[key]
    return Object.assign(target,value??{})
  }

  // The original beforeEach rebuilt every record, which needs the Jest transaction rollback.
  // Neither server rewinds here, so the shared graph is built once and only the draft order, which
  // each case asserts on, is replaced.
  async function graph(){
    // Market resolves the draft region out of public.region, where the seeded reg_us is the demo
    // tenant's USD row (native/admin/edits/20_drafts.sql:514-517), and its country claim refuses a
    // second US region, so the pinned create is read back rather than minted there. The cases never
    // name the region; they only need the USD one the shipping and variant prices are read in.
    if(!region.id){
      const listed=(await read("/admin/regions")).regions??[]
      const usd=listed.find(({currency_code:code})=>code==="usd")
      fill(region,market
        ?usd??listed.find(({id})=>id==="reg_us")??{id:"reg_us"}
        :(await write("post","/admin/regions",
          {name:"USA",currency_code:"usd",countries:["US"]})).region??usd)
    }
    // Market answers a channel create with `channel` and keeps it out of `sales_channel`, so the
    // member stays absent on its draft. That is the shape its item lookup wants: a channel on the
    // draft would demand a product link the pinned graph never files.
    if(!salesChannel.id) fill(salesChannel,(await write("post","/admin/sales-channels",
      {name:"test"})).sales_channel)
    if(!stockLocation.id) fill(stockLocation,(await write("post","/admin/stock-locations",
      {name:"test location"})).stock_location)
    if(!shippingProfile.id) fill(shippingProfile,(await write("post","/admin/shipping-profiles",
      {name:"test shipping profile",type:"default"})).shipping_profile)
    if(!fulfillmentSet.id){
      const sets=(await write("post",`/admin/stock-locations/${stockLocation.id}/fulfillment-sets`+
        "?fields=*fulfillment_sets",{name:`Test-${shippingProfile.id}`,type:"test-type"}))
        .stock_location?.fulfillment_sets
      fill(fulfillmentSet,(await write("post",`/admin/fulfillment-sets/${sets?.[0]?.id}/service-zones`,
        {name:`Test-${shippingProfile.id}`,geo_zones:[{type:"country",country_code:"us"}]})).fulfillment_set)
    }
    await write("post",`/admin/stock-locations/${stockLocation.id}/fulfillment-providers`,
      {add:[FLAT_PROVIDER_ID,CALCULATED_PROVIDER_ID]})
    await write("post",`/admin/stock-locations/${stockLocation.id}/sales-channels`,
      {add:[salesChannel.id]})
    const serviceZoneId=fulfillmentSet.service_zones?.[0]?.id
    if(!flatShippingOption.id) fill(flatShippingOption,(await write("post","/admin/shipping-options",{
      name:"Flat shipping option",
      service_zone_id:serviceZoneId,
      shipping_profile_id:shippingProfile.id,
      provider_id:FLAT_PROVIDER_ID,
      price_type:"flat",
      type:{label:"Test type",description:"Test description",code:"test-code"},
      prices:[{currency_code:"usd",amount:5}],
      rules:[],
    })).shipping_option)
    if(!calculatedShippingOption.id){
      fill(calculatedShippingOption,(await write("post","/admin/shipping-options",{
        name:"Calculated shipping option",
        service_zone_id:serviceZoneId,
        shipping_profile_id:shippingProfile.id,
        provider_id:CALCULATED_PROVIDER_ID,
        price_type:"calculated",
        type:{label:"Test type",description:"Test description",code:"test-code"},
        prices:[],
        rules:[],
      })).shipping_option)
    }
    if(!product.id){
      const inventoryItem=(await write("post","/admin/inventory-items",{sku:"shirt"})).inventory_item
      await write("post",`/admin/inventory-items/${inventoryItem?.id}/location-levels`,
        {location_id:stockLocation.id,stocked_quantity:100})
      // Market publishes a variant product from its own key list, which has no shipping profile
      // beside variants (95_store_publication.sql), so the link is only sent where it is read. No
      // pinned case prices from the product profile; the option carries its own.
      const variant={
        title:"L shirt",
        options:{size:"large"},
        inventory_items:[{inventory_item_id:inventoryItem?.id,required_quantity:1}],
        prices:[{currency_code:"usd",amount:10}],
      }
      fill(product,(await write("post","/admin/products",{
        title:"Shirt",
        status:ProductStatus.PUBLISHED,
        ...(market?{}:{shipping_profile_id:shippingProfile.id}),
        options:[{title:"size",values:["large"]}],
        variants:[variant],
      })).product)
    }
  }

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

  const beginEdit=()=>api.post(`/admin/draft-orders/${testDraftOrder.id}/edit`,{},adminHeaders)
  const addItem=(quantity)=>api.post(`/admin/draft-orders/${testDraftOrder.id}/edit/items`,
    {items:[{variant_id:product.variants?.[0]?.id,quantity}]},adminHeaders)
  const addShippingMethod=(shipping_option_id,custom_amount)=>api.post(
    `/admin/draft-orders/${testDraftOrder.id}/edit/shipping-methods`,
    custom_amount===undefined?{shipping_option_id}:{shipping_option_id,custom_amount},adminHeaders)
  const confirmEdit=()=>api.post(`/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,{},adminHeaders)
  const getDraftOrder=async()=>(await api.get(`/admin/draft-orders/${testDraftOrder.id}`,adminHeaders))
    .data.draft_order

  describe(name+" Admin draft order calculated shipping",()=>{
    beforeEach(async()=>{
      await graph()
      await draft()
    })
    cases({calculatedShippingOption,flatShippingOption,PRICE_PER_ITEM,
      beginEdit,addItem,addShippingMethod,confirmEdit,getDraftOrder})
  })
}
