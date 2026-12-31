import {it} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {products} from "../product/fixture.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for(const server of directories()) products(server,fixture=>{
  cases(fixture)
  if(server.name!=="market") return
  const {api,adminHeaders,storeHeaders}=server
  it("rolls back a partial variant update when the subsequent create has invalid prices",async()=>{
    const {id,variants}=fixture.publishedProduct
    const path="/admin/products/"+id
    const read=async()=>(await api.get(path+"?fields=*variants.prices",adminHeaders)).data.product.variants
    const before=await read()
    await api.post(path+"/variants/batch",{
      update:[{id:variants[0].id,title:"Temporary",prices:[{currency_code:"usd",amount:42}]}],
      create:[{title:"Invalid",prices:[{currency_code:"usd",amount:-1}]}]
    },{...adminHeaders,validateStatus:s=>s===400})
    assert.deepEqual(await read(),before)
  })
  it("keeps Store filters aligned with variant edits and rolls back invalid choices",async()=>{
    const {id,options,variants}=fixture.publishedProduct
    // Admin serves the Store API to the tenant bearer on its retail channel, so the Store-read
    // cases below must put the fixture product on the seeded retail row.
    await api.post("/admin/products/"+id,{sales_channels:[{id:"retail"}]},adminHeaders)
    const size=options.find(o=>o.title==="size")
    const matches=async value=>(await api.get("/store/products?id="+id+
      "&variants.options[option_id]="+size.id+"&variants.options[value]="+value,storeHeaders)).data.count
    const variant="/admin/products/"+id+"/variants/"+variants[0].id
    assert.equal(await matches("large"),1)
    await api.post(variant,{options:{size:"small",color:"green"}},adminHeaders)
    assert.equal(await matches("large"),0)
    assert.equal(await matches("small"),1)
    await api.post(variant,{options:{size:"large",color:"missing"}},
      {...adminHeaders,validateStatus:s=>s===400})
    assert.equal(await matches("small"),1)
  })
  it("keeps tied option ranks stable and exposes the same shared option in Store reads",async()=>{
    const {id}=fixture.publishedProduct
    await api.post("/admin/products/"+id,{sales_channels:[{id:"retail"}]},adminHeaders)
    const {data:{product_option:shared}}=await api.post("/admin/product-options",
      {title:"Finish",values:["Matte","Gloss"]},adminHeaders)
    const path="/admin/products/"+id+"/options/batch"
    const {data:{product}}=await api.post(path,{add:[shared.id],ranks:{Finish:0}},adminHeaders)
    assert.deepEqual(product.options.map(o=>o.title),["size","Finish","color"])
    const {data:{products:rows}}=await api.get("/store/products?id="+id+"&option_id[]="+shared.id+
      "&fields=options.id,options.title,options.values.value",storeHeaders)
    assert.deepEqual(rows[0].options.map(o=>o.id),product.options.map(o=>o.id))
    assert.equal(rows[0].options[1].title,"Finish")
    assert.deepEqual(rows[0].options[1].values.map(v=>v.value),["Matte","Gloss"])
  })
  it("rolls back channels, taxonomy and prices when a later variant belongs to another product",async()=>{
    const path="/admin/products/"+fixture.baseProduct.id
    const read=async()=>(await api.get(path+"?fields=+categories.id",adminHeaders)).data.product
    await api.post(path,{sales_channels:[{id:"retail"}]},adminHeaders)
    const before=await read()
    assert.ok(before.sales_channels.length && before.tags.length && before.variants[0].prices.length)
    await api.post(path,{
      sales_channels:[],tags:[],collection_id:null,
      variants:[
        {id:before.variants[0].id,prices:[{currency_code:"usd",amount:1234}]},
        {id:fixture.publishedProduct.variants[0].id,title:"Wrong product"},
      ],
    },{...adminHeaders,validateStatus:s=>s===404})
    assert.deepEqual(await read(),before)
  })
  it("resolves simultaneous generated handles but refuses explicit duplicates",async()=>{
    const create=async()=> (await api.post("/admin/products",fixture.getProductFixture({
      title:"Matching titles",shipping_profile_id:fixture.shippingProfile.id
    }),adminHeaders)).data.product
    const pair=await Promise.all([create(),create()])
    assert.equal(new Set(pair.map(row=>row.handle)).size,2)
    assert.ok(pair.some(row=>row.handle==="matching-titles"))
    await api.post("/admin/products",{title:"Different title",handle:"matching-titles",variants:[]},
      {...adminHeaders,validateStatus:s=>s===409})
  })
  it("exposes a draft to the Store only while published and rejects an invalid transition",async()=>{
    const path="/products/"+fixture.baseProduct.id
    await api.post("/admin"+path,{sales_channels:[{id:"retail"}]},adminHeaders)
    const visible=async status=>api.get("/store"+path,{...storeHeaders,validateStatus:s=>s===status})
    await visible(404)
    await api.post("/admin"+path,{status:"published"},adminHeaders)
    assert.equal((await visible(200)).data.product.id,fixture.baseProduct.id)
    await api.post("/admin"+path,{status:"unknown",title:"Rejected"},
      {...adminHeaders,validateStatus:s=>s===400})
    assert.equal((await visible(200)).data.product.title,fixture.baseProduct.title)
    await api.post("/admin"+path,{status:"draft"},adminHeaders)
    await visible(404)
  })
})
