import assert from "node:assert/strict"
import {readFileSync} from "node:fs"
import axios from "axios"
import {compare,timer} from "../paired.mjs"

const fixture=JSON.parse(readFileSync(process.env.FIXTURE))
const stores=[]
for (const name of ["market","medusa"]) {
  const market=name==="market"
  const api=axios.create({baseURL:market?process.env.MARKET_BASE:"http://127.0.0.1:18529",timeout:10000})
  const admin=market?{headers:{Authorization:"Bearer admin"}}:{auth:{username:fixture.admin,password:""}}
  const post=async(path,data)=>(await api.post("/admin/"+path,data,admin)).data
  const region=market?(await post("regions",{name:"US",currency_code:"usd"})).region.id:fixture.region
  const channel=await post("sales-channels",{name:"Variant benchmark",
    ...(market?{id:"variant-bench",kind:"online",currency:"usd"}:{})})
  const id=(channel.channel??channel.sales_channel).id
  const {api_key}=await post("api-keys",{title:"One channel",type:"publishable"})
  await post("api-keys/"+api_key.id+"/sales-channels",{add:[id]})
  const warehouse=await post("stock-locations",{name:"Variant depot",...(market?{id:"variant-depot",country:"us"}:{})})
  const location=(warehouse.location??warehouse.stock_location).id
  await post("stock-locations/"+location+"/sales-channels",{add:[id],remove:[]})
  const {inventory_item}=await post("inventory-items",{sku:"cups"})
  await post("inventory-items/"+inventory_item.id+"/location-levels",{location_id:location,stocked_quantity:10})
  const {product}=await post("products",{title:"Cup",status:"published",sales_channels:[{id}],
    ...(!market?{shipping_profile_id:fixture.profile}:{}),options:[{title:"size",values:["regular"]}],
    variants:[{title:"regular",sku:"regular-cup",options:{size:"regular"},prices:[{currency_code:"usd",amount:25}],
      inventory_items:[{inventory_item_id:inventory_item.id,required_quantity:1}]}]})
  const headers={"x-publishable-api-key":market?api_key.id:api_key.token,...(market?{Authorization:"Bearer alice"}:{})}
  stores.push({name,api,headers,region,product,id})
}
await compare(stores,async ({api,headers,region,product,id})=>{
  const {measure,times}=timer()
  const path="/store/product-variants"
  const variant=product.variants[0].id
  const list=await measure("list",()=>api.get(path+"?sales_channel_id[]="+id+"&fields=+inventory_quantity",{headers}))
  assert.equal(list.count,1)
  assert.equal(list.variants[0].id,variant)
  assert.equal(list.variants[0].inventory_quantity,10)
  const detail=await measure("price",()=>api.get(path+"/"+variant+"?region_id="+region+"&fields=calculated_price",{headers}))
  assert.equal(detail.variant.id,variant)
  assert.equal(detail.variant.calculated_price.currency_code,"usd")
  assert.equal(detail.variant.calculated_price.calculated_amount,25)
  times.total=times.list+times.price
  return times
})
