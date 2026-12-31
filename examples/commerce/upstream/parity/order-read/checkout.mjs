import {randomUUID} from "node:crypto"

// Market seeds no retail sales channel and no country for a stock location, yet completion needs
// both: the channel attach 404s on an unknown channel and fulfillment sets 400 on a country-less
// location. Their ids are fixed, so a repeat create by the sibling order suites is expected.
const native=process.env.COMMERCE_SUBJECT==="native"
const depot="order-depot"

export async function orderCheckout({api,adminHeaders,storeHeaders},stock=20){
  const admin=async(path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data
  const store=async(path,body)=>(await api.post("/store/"+path,body,storeHeaders)).data
  const mint=async(path,body)=>(await api.post("/admin/"+path,body,
    {...adminHeaders,validateStatus:status=>status<300||status===409})).data
  let location
  if(native){
    await mint("sales-channels",{id:"retail",name:"Order retail",kind:"retail",currency:"usd"})
    const {stock_location:placed}=await mint("stock-locations",{id:depot,name:"Order depot",country:"us"})
    location=placed??{id:depot}
    // Market refuses a store cart that names a sales channel it cannot scope to a publishable key,
    // so the fixed retail channel is attached to one and the shopper client carries it.
    const {api_key:key}=await mint("api-keys",{title:"Order reads",type:"publishable"})
    if(key?.id){
      await mint("api-keys/"+key.id+"/sales-channels",{add:["retail"]})
      storeHeaders.headers["x-publishable-api-key"]=key.id
    }
  }else{
    location=(await admin("stock-locations",{name:"Order depot"})).stock_location
  }
  await admin("stock-locations/"+location.id+"/sales-channels",{add:["retail"]})
  await admin("stock-locations/"+location.id+"/fulfillment-providers",{add:["manual_manual"]})
  const {shipping_profile:profile}=await admin("shipping-profiles",{name:"Parcel",type:"default"})
  const {stock_location:linked}=await admin("stock-locations/"+location.id+
    "/fulfillment-sets?fields=*fulfillment_sets",{name:"Dispatch",type:"shipping"})
  await admin("fulfillment-sets/"+linked.fulfillment_sets[0].id+"/service-zones",
    {id:"order-zone",name:"US",country:"us"})
  const {shipping_option:shippingOption}=await admin("shipping-options",{
    name:"Parcel express",service_zone_id:"order-zone",shipping_profile_id:profile.id,
    provider_id:"manual_manual",price_type:"flat",prices:[{currency_code:"usd",amount:300}],
    type:{label:"Express",description:"Parcel express",code:"express"},
  })
  const {inventory_item:inventory}=await admin("inventory-items",{sku:"travel-bag"})
  await admin("inventory-items/"+inventory.id+"/location-levels",{location_id:location.id,stocked_quantity:stock})
  const {product}=await admin("products",{
    title:"Travel bag",status:"published",shipping_profile_id:profile.id,
    sales_channels:[{id:"retail"}],options:[{title:"Size",values:["S"]}],
    variants:[{title:"Small",inventory_items:[{inventory_item_id:inventory.id,required_quantity:1}],options:{Size:"S"},
      prices:[{currency_code:"usd",amount:1000}]}],
  })
  return async()=>{
    const email="tony@stark-industries.com"
    const shipping_address={address_1:"test address 1",address_2:"test address 2",city:"ny",
      country_code:"us",province:"ny",postal_code:"94016"}
    const billing_address={...shipping_address,address_1:"test billing address 1",address_2:"test billing address 2"}
    const {cart}=await store("carts",{region_id:"reg_us",sales_channel_id:"retail",email,
      shipping_address,billing_address,items:[{variant_id:product.variants[0].id,quantity:1}]})
    const {cart:quoted}=await store("carts/"+cart.id+"/quote",{
      email,address:shipping_address.address_1,country:"us",province:"ny",coupon:"",option_id:shippingOption.id})
    const {payment_collection:collection}=await store("payment-collections",{cart_id:cart.id})
    await store("payment-collections/"+collection.id+"/payment-sessions",{provider_id:"pp_system_default"})
    const {data:{order:placed}}=await api.post("/store/carts/"+cart.id+"/complete",{},
      {headers:{...storeHeaders.headers,"If-Match":'"'+quoted.version+'"',"Idempotency-Key":randomUUID(),
        Prefer:"return=representation"}})
    const detail=async(query="")=>(await api.get("/admin/orders/"+placed.id+(query?"?"+query:""),adminHeaders)).data.order
    return {detail,placed,shipping_address,billing_address,quoted,collection,shippingOption,inventory}
  }
}
