import {describe,before,beforeEach,afterEach} from "node:test"
import assert from "node:assert/strict"

// Upstream integration-tests/http/__tests__/product/admin/product.spec.ts pins a database
// snapshot taken in beforeAll. Both servers here are shared disposable applications, so each
// case instead starts from an empty catalog and rebuilds the same rows over Admin HTTP.
const creates={
  "/admin/products":"product",
  "/admin/collections":"collection",
  "/admin/product-types":"product_type",
  "/admin/product-tags":"product_tag",
  "/admin/product-options":"product_option",
  "/admin/product-categories":"product_category",
  "/admin/price-lists":"price_list",
  "/admin/sales-channels":"sales_channel",
  "/admin/shipping-profiles":"shipping_profile",
  "/admin/stock-locations":"stock_location",
  "/admin/inventory-items":"inventory_item",
  "/admin/reservations":"reservation"
}
// The upstream options suite adds two global options in a nested beforeEach.
const optionsCases=new Set([
  "should link existing options to product",
  "should unlink existing options from product",
  "should link a new options to product",
  "should return the product's options in the order they were created and append linked options",
  "should reorder the product's options",
  "should order the product's options as their ids are passed on update",
  "should throw when ranking an option that isn't linked to the product",
  "should rank the values of an exclusive option",
  "should throw when ranking the values of a global option"
])
// integration-tests/helpers/fixtures.ts, transcribed without its type annotation.
const getProductFixture=overrides=>({
  title:"Test fixture",
  description:"test-product-description",
  status:"draft",
  images:[{url:"test-image.png"},{url:"test-image-2.png"}],
  options:[{title:"size",values:["large","small"]},{title:"color",values:["green"]}],
  variants:[{
    title:"Test variant",
    prices:[
      {currency_code:"usd",amount:100},
      {currency_code:"eur",amount:45},
      {currency_code:"dkk",amount:30}
    ],
    options:{size:"large",color:"green"}
  }],
  ...(overrides??{})
})

const getPricelistFixture=overrides=>({
  title:"Winter sales",description:"Winter sale. 25% off selected items.",type:"sale",status:"active",
  starts_at:"2022-07-01T00:00:00.000Z",ends_at:"2022-07-31T00:00:00.000Z",prices:[],...overrides
})

export function products({name,api,adminHeaders},cases){
  describe(name+" Admin products",()=>{
    const fixture=Object.fromEntries(["baseProduct","proposedProduct","publishedProduct","deletedProduct",
      "baseCollection","publishedCollection","baseType","baseTag1","baseTag2","newTag","shippingProfile",
      "colorOption","sizeOption"].map(key=>[key,{}]))
    const created=[]
    api.interceptors.response.use(response=>{
      if(response.config.method!=="post") return response
      const route=(response.config.url??"").split("?")[0]
      if(route==="/admin/products/batch"){
        for(const row of response.data.created??[]) created.push([route.replace("/batch",""),row.id])
        return response
      }
      const key=creates[route]
      if(key&&response.data[key]?.id) created.push([route,response.data[key].id])
      return response
    })
    before(async()=>{
      // The pinned bodies price variants in usd, eur and dkk. Upstream's Jest environment
      // already has all three, the disposable servers only link usd by default.
      if(name==="market") await api.post("/admin/regions",
        {id:"eur",name:"European pricing",country:"de",currency:"eur",tax_bps:0},adminHeaders)
      const rows=((await api.get("/admin/currencies?limit=100",adminHeaders)
        .catch(()=>({data:{}}))).data.currencies)??[]
      for(const code of ["usd","eur","dkk"]){
        if(rows.some(row=>row.code===code)) continue
        await api.post("/admin/currencies",{code},adminHeaders).catch(()=>{})
      }
    })
    const empty=row=>{
      for(const key of Object.keys(row)) delete row[key]
    }
    // Each setup sends the pinned request body, so a server that refuses it fails the case
    // instead of being fed a substitute shape.
    const create=async(key,route,body)=>{
      const {data}=await api.post(route,body,adminHeaders)
      const row=data[creates[route]]
      assert.ok(row?.id,name+" refused "+JSON.stringify(body))
      empty(fixture[key])
      Object.assign(fixture[key],row)
    }
    const setup=async()=>{
      await create("baseCollection","/admin/collections",{title:"base-collection"})
      await create("publishedCollection","/admin/collections",{title:"proposed-collection"})
      await create("baseType","/admin/product-types",{value:"test-type"})
      await create("baseTag1","/admin/product-tags",{value:"123"})
      await create("baseTag2","/admin/product-tags",{value:"456"})
      await create("newTag","/admin/product-tags",{value:"new-tag"})
      await create("shippingProfile","/admin/shipping-profiles",{name:"default",type:"default"})
      await create("baseProduct","/admin/products",getProductFixture({
        title:"Base product",
        collection_id:fixture.baseCollection.id,
        type_id:fixture.baseType.id,
        tags:[{id:fixture.baseTag1.id},{id:fixture.baseTag2.id}],
        shipping_profile_id:fixture.shippingProfile.id,
        images:[{url:"image-one"},{url:"image-two"}]
      }))
      await create("proposedProduct","/admin/products",getProductFixture({
        title:"Proposed product",
        status:"proposed",
        tags:[{id:fixture.newTag.id}],
        type_id:fixture.baseType.id,
        shipping_profile_id:fixture.shippingProfile.id
      }))
      await create("publishedProduct","/admin/products",getProductFixture({
        title:"Published product",
        status:"published",
        collection_id:fixture.publishedCollection.id,
        tags:[{id:fixture.baseTag1.id},{id:fixture.baseTag2.id}],
        shipping_profile_id:fixture.shippingProfile.id
      }))
      await create("deletedProduct","/admin/products",getProductFixture({
        title:"Deleted product",
        shipping_profile_id:fixture.shippingProfile.id
      }))
      await api.delete("/admin/products/"+fixture.deletedProduct.id,adminHeaders)
    }
    const setupOptions=async()=>{
      await create("colorOption","/admin/product-options",{title:"Color",values:["Red","Blue"]})
      await create("sizeOption","/admin/product-options",{title:"Size",values:["L","M"]})
    }
    // Live counts are pinned to the fixture, so anything another suite left behind goes first.
    const sweep=async strict=>{
      for(let pass=0;pass<5;pass++){
        const rows=((await api.get("/admin/products?limit=100",adminHeaders)
          .catch(()=>({data:{}}))).data.products)??[]
        if(!rows.length) return
        for(const row of rows) await api.delete("/admin/products/"+row.id,adminHeaders).catch(()=>{})
      }
      // A leftover record is only reported on the way in, so it cannot mask the case that
      // left it behind.
      if(strict) assert.fail(name+" kept products that refuse deletion")
    }
    async function cleanup(strict){
      for(const [route,id] of created) {
        if(route==="/admin/reservations") await api.delete(route+"/"+id,adminHeaders)
      }
      await sweep(strict)
      // Dependents go first: a variant's inventory item, then the option, tag, collection,
      // price list, channel, location, profile and product that referenced it.
      while(created.length){
        const [route,id]=created.pop()
        if(route!=="/admin/reservations") await api.delete(route+"/"+id,adminHeaders).catch(()=>{})
      }
    }
    beforeEach(async t=>{
      await cleanup(true)
      await setup()
      if(optionsCases.has(t.name)) await setupOptions()
    })
    afterEach(()=>cleanup(false))
    cases({api,adminHeaders,getProductFixture,getPricelistFixture,...fixture})
  })
}
