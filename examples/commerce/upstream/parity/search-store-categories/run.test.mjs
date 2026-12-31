import assert from "node:assert/strict"
import {before,beforeEach,afterEach,describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT,"native")
const [{api,adminHeaders,storeHeaders:identity}] = directories()
// Every pinned case passes storeHeaders itself, so the publishable key is filled in once the lane
// has issued it and the bearer identity from the shared fixture keeps the store routes reachable.
const storeHeaders={headers:{...identity.headers}}

const holders=["productCategory1","productCategory2","retailChannel","wholesaleChannel","parent","publicChild",
  "internalChild","inactiveChild","internalParent","childOfInternal"]
const fixture=Object.fromEntries(holders.map(name=>[name,{}]))
const products=[]
const categoryPath="/admin/product-categories"
const post=(path,body)=>api.post("/admin/"+path,body,adminHeaders)
const empty=row=>{
  for(const key of Object.keys(row)) delete row[key]
  return row
}
// The pinned bodies read these holders, so a refill clears the previous row before storing the next.
const bind=(holder,row,label)=>{
  assert.ok(row?.id,"the native lane refused "+label)
  return Object.assign(empty(holder),row)
}

// Each setup sends the pinned request body, so a server that refuses it fails the case
// instead of being fed a substitute shape.
async function createCategory(data,productIds){
  const created=(await api.post(categoryPath,data,adminHeaders)).data.product_category
  assert.ok(created?.id,"the native lane refused the pinned category body "+JSON.stringify(data))
  await api.post(categoryPath+"/"+created.id+"/products",{add:productIds},adminHeaders)
  return (await api.get(categoryPath+"/"+created.id+"?fields=*products",adminHeaders))
    .data.product_category
}
async function createProduct(title,status,channelId){
  const {data}=await post("products",{
    title,
    status,
    sales_channels:[{id:channelId}],
    options:[{title:"size",values:["one"]}],
    variants:[{title:"one",options:{size:"one"},prices:[{currency_code:"usd",amount:10}]}],
  })
  assert.ok(data.product?.id,"the native lane refused the pinned product body for "+title)
  products.push("/admin/products/"+data.product.id)
  return data.product
}
async function createSalesChannel(name){
  return (await post("sales-channels",{name})).data.sales_channel
}

// The pinned declarations sit in four upstream describes. Only the first carries a beforeEach that
// creates two visible categories. One run consumes its group by declaration order.
const order=[
  ["publishable","returns the external_id on id lookups"],
  ["publishable","it filters on the external_id field"],
  ["missing","returns 404 when the category does not exist"],
  ["missing","returns 404 for an inactive category"],
  ["missing","returns 404 for an internal category"],
  ["nested","does not return hidden children when listing categories"],
  ["nested","does not return a hidden parent when listing categories"],
  ["nested","does not return hidden children when retrieving a category"],
  ["nested","does not return a hidden parent when retrieving a category"],
  ["products","does not expand unpublished products on a category"],
  ["products","does not expand unpublished products through category_children"],
  ["products","does not expand unpublished products when listing categories"],
]

describe("Store product categories by publishable key",()=>{
  const queue=new Map()
  for(const [group,title] of order) queue.set(title,[...(queue.get(title)??[]),group])
  const rows=async()=>(await api.get(categoryPath,adminHeaders).catch(()=>({data:{}}))).data
    .product_categories??[]
  const depth=(row,all)=>{
    let count=0,walked=new Set(),up=row.parent_category_id
    while(up&&!walked.has(up)){
      walked.add(up)
      up=(all.find(entry=>entry.id===up)??{}).parent_category_id
      count++
    }
    return count
  }
  // Medusa restores its database snapshot between cases. The native lane instead starts every
  // case from an empty category registry, so a hidden node cannot be answered by a leftover row
  // that shares a name or an external id.
  async function purge(strict){
    while(products.length) await api.delete(products.pop(),adminHeaders).catch(()=>{})
    for(let pass=0;pass<8;pass++){
      const all=await rows()
      if(!all.length) return
      for(const row of [...all].sort((a,b)=>depth(b,all)-depth(a,all))){
        await api.delete(categoryPath+"/"+row.id,adminHeaders).catch(()=>{})
      }
    }
    // A leftover record is only reported on the way in, so it cannot mask the case that
    // left it behind.
    if(strict) assert.fail("the native lane kept product categories that refuse deletion")
  }
  const setups={
    async publishable(){
      bind(fixture.productCategory1,await createCategory(
        {name:"test",is_internal:false,is_active:true,external_id:"ext-id-1"},[]),"the pinned category body")
      bind(fixture.productCategory2,await createCategory(
        {name:"test2",is_internal:false,is_active:true,handle:"test-2",external_id:"ext-id-2"},[]),
        "the pinned category body")
    },
    async missing(){},
    async nested(){
      bind(fixture.parent,await createCategory({name:"parent",is_internal:false,is_active:true},[]),
        "the pinned parent")
      bind(fixture.publicChild,await createCategory({name:"public child",is_internal:false,is_active:true,
        parent_category_id:fixture.parent.id},[]),"the pinned public child")
      bind(fixture.internalChild,await createCategory({name:"internal child",is_internal:true,is_active:true,
        parent_category_id:fixture.parent.id},[]),"the pinned internal child")
      bind(fixture.inactiveChild,await createCategory({name:"inactive child",is_internal:false,is_active:false,
        parent_category_id:fixture.parent.id},[]),"the pinned inactive child")
      bind(fixture.internalParent,await createCategory({name:"internal parent",is_internal:true,
        is_active:true},[]),"the pinned internal parent")
      bind(fixture.childOfInternal,await createCategory({name:"child of internal",is_internal:false,
        is_active:true,parent_category_id:fixture.internalParent.id},[]),"the pinned nested child")
    },
    // The published-products describe has no beforeEach; each case creates its own products.
    async products(){}
  }
  before(async()=>{
    // The publishable key carries only the retail channel, so a product published solely on the
    // wholesale channel has to stay out of every category expansion.
    const key=await post("api-keys",{title:"Category store",type:"publishable"})
    assert.ok(key.data.api_key?.id,"the native lane refused the pinned publishable key body")
    storeHeaders.headers["x-publishable-api-key"]=key.data.api_key.id
    bind(fixture.retailChannel,await createSalesChannel("retail"),"the pinned retail channel")
    bind(fixture.wholesaleChannel,await createSalesChannel("wholesale"),"the pinned wholesale channel")
    await post("api-keys/"+key.data.api_key.id+"/sales-channels",{add:[fixture.retailChannel.id]})
  })
  beforeEach(async t=>{
    const group=queue.get(t.name)?.shift()
    assert.ok(group,"no pinned beforeEach for "+t.name)
    await purge(true)
    await setups[group]()
  })
  afterEach(()=>purge(false))
  cases({api,adminHeaders,storeHeaders,createCategory,createProduct,
    retailChannel:fixture.retailChannel,wholesaleChannel:fixture.wholesaleChannel,...fixture})
})
