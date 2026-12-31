import {describe,before,beforeEach,afterEach} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// Upstream takes a database snapshot in beforeAll and restores it before every case, so each case
// sees a base product with exactly one variant carrying its auto-created inventory item, plus one
// separately created item already linked at required_quantity 5. Both servers here keep their rows,
// so the runner rebuilds that state per case from the pinned request bodies.
const getProductFixture=(overrides)=>({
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
      {currency_code:"dkk",amount:30},
    ],
    options:{size:"large",color:"green"},
  }],
  ...overrides,
})

for (const {api,name,adminHeaders} of directories()) {
  describe(name+" Admin product variant inventory links", () => {
    const baseProduct={}
    const inventoryItem={}
    const shippingProfile={}
    const created=[]
    api.interceptors.response.use(response=>{
      if (response.config.method!=="post") return response
      const route=(response.config.url??"").split("?")[0]
      const row=route==="/admin/products" ? response.data.product
        : route==="/admin/inventory-items" ? response.data.inventory_item : null
      if (row?.id) created.unshift([route,row.id])
      return response
    })
    const pin=(target,row)=>{
      assert.ok(row?.id,name+" refused the pinned request body")
      for (const key of Object.keys(target)) delete target[key]
      Object.assign(target,row)
    }
    // Dependents first: the link, then the item, then the product that priced it.
    const cleanup=async()=>{
      while (created.length) {
        const [route,id]=created.pop()
        await api.delete(route+"/"+id,adminHeaders).catch(()=>{})
      }
    }
    before(async()=>{
      // The pinned fixture prices the variant in usd, eur and dkk. Upstream's Jest environment
      // already has all three; the disposable servers only link usd by default.
      const rows=((await api.get("/admin/currencies?limit=100",adminHeaders)
        .catch(()=>({data:{}}))).data.currencies)??[]
      for (const code of ["usd","eur","dkk"]) {
        if (rows.some(row=>row.code===code)) continue
        await api.post("/admin/currencies",{code},adminHeaders).catch(()=>{})
      }
      pin(shippingProfile,(await api.post("/admin/shipping-profiles",
        {name:"default",type:"default"},adminHeaders)).data.shipping_profile)
    })
    beforeEach(async()=>{
      await cleanup()
      pin(baseProduct,(await api.post("/admin/products",
        getProductFixture({title:"Base product",shipping_profile_id:shippingProfile.id}),
        adminHeaders)).data.product)
      pin(inventoryItem,(await api.post("/admin/inventory-items",{sku:"12345"},
        adminHeaders)).data.inventory_item)
      // Upstream's update/delete beforeEach links the item onto the base variant at quantity 5.
      const variant=baseProduct.variants?.[0]?.id
      assert.ok(variant,name+" refused the pinned base product variants")
      await api.post(`/admin/products/${baseProduct.id}/variants/${variant}/inventory-items`,
        {inventory_item_id:inventoryItem.id,required_quantity:5},adminHeaders)
    })
    afterEach(()=>cleanup())
    cases({api,adminHeaders,baseProduct,inventoryItem,shippingProfile,getProductFixture})
  })
}
