import {describe,before,beforeEach} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The pinned beforeAll builds its product with getProductFixture from
// integration-tests/helpers/fixtures.ts. This is the same create body the helper returns,
// including its comments about the v2 input changes.
const getProductFixture = (overrides) => ({
  title: "Test fixture",
  description: "test-product-description",
  status: "draft",
  // BREAKING: Images input changed from string[] to {url: string}[]
  images: [{ url: "test-image.png" }, { url: "test-image-2.png" }],
  // BREAKING: Options input changed from {title: string}[] to {title: string, values: string[]}[]
  options: [
    { title: "size", values: ["large", "small"] },
    { title: "color", values: ["green"] },
  ],
  variants: [
    {
      title: "Test variant",
      prices: [
        {
          currency_code: "usd",
          amount: 100,
        },
        {
          currency_code: "eur",
          amount: 45,
        },
        {
          currency_code: "dkk",
          amount: 30,
        },
      ],
      // BREAKING: Options input changed from {value: string}[] to {[optionTitle]: optionValue} map
      options: {
        size: "large",
        color: "green",
      },
    },
  ],
  ...(overrides ?? {}),
})

// The variant prices the pinned fixture starts with, restored before each case so the
// region price case sees the same variant it would have seen after a snapshot restore.
const PINNED_PRICES = [
  { currency_code: "usd", amount: 100 },
  { currency_code: "eur", amount: 45 },
  { currency_code: "dkk", amount: 30 },
]

for (const {api,name,adminHeaders} of directories()) {
  const market = name === "market"
  const baseCollection={},baseType={},baseProduct={},baseRegion={},baseCategory={}
  const baseTag1={},baseTag2={},baseTag3={},newTag={},shippingProfile={}
  let preexisting=new Set()
  let uploads=0

  // Every setup call sends the pinned request body and reads the pinned envelope key, so a
  // server that refuses the request or answers in another shape fails the case instead of
  // being handed a substitute.
  const make=async (path,key,body)=>{
    const {data}=await api.post(path,body,adminHeaders)
    assert.ok(data?.[key]?.id,name+" refused POST "+path+" with "+JSON.stringify(body))
    return data[key]
  }
  // A refused read is reported as an empty result, which is what a fresh snapshot holds.
  const get=async (path)=>(await api.get(path,adminHeaders).catch(()=>({}))).data??{}
  const listProducts=async ()=>((await get("/admin/products?limit=100")).products??[])
    .map(({id})=>id)

  // Upstream reads its rows from the resolved file module. Admin keeps an uploaded artifact
  // under the handle the caller supplies, while Medusa mints a file id from a multipart body
  // and its uploads route is configured with upload.array("files").
  const fileModule={
    async createFiles({filename,content,mimeType}){
      if (market) {
        const artifact=await make("/admin/uploads","artifact",
          {id:"parity-import-"+(++uploads),name:filename,media_type:mimeType,content})
        return {id:artifact.id}
      }
      const form=new FormData()
      form.append("files",new Blob([content],{type:mimeType}),filename)
      const {data}=await api.post("/admin/uploads",form,adminHeaders)
      assert.ok(data.files?.[0]?.id,name+" refused the upload of "+filename)
      return {id:data.files[0].id}
    },
  }

  // The pinned suite waits on the in-process event bus for the notification.created event
  // that the import workflow emits once its chunks are applied. The harness has no bus, so
  // the wait watches the persisted record of that same event through Admin notifications.
  // A server that never records one settles after the poll budget so the case still reaches
  // its own assertions instead of failing inside the fixture.
  const notified=async ()=>((await get("/admin/notifications")).notifications??[])
    .map(({id})=>id)
  const eventBus={
    async wait(){
      const seen=new Set(await notified())
      for (let tick=0;tick<40;tick++){
        await new Promise((settle)=>setTimeout(settle,250))
        if ((await notified()).some((id)=>!seen.has(id))) return true
      }
      return false
    },
  }

  async function seed(){
    preexisting=new Set(await listProducts())
    Object.assign(baseCollection,await make("/admin/collections","collection",{title:"base-collection"}))
    Object.assign(baseType,await make("/admin/product-types","product_type",{value:"test-type"}))
    Object.assign(baseTag1,await make("/admin/product-tags","product_tag",{value:"tag-123"}))
    Object.assign(baseTag2,await make("/admin/product-tags","product_tag",{value:"tag-123_1"}))
    Object.assign(baseTag3,await make("/admin/product-tags","product_tag",{value:"tag-456"}))
    Object.assign(newTag,await make("/admin/product-tags","product_tag",{value:"new-tag"}))
    Object.assign(shippingProfile,await make("/admin/shipping-profiles","shipping_profile",
      {name:"Test",type:"default"}))
    Object.assign(baseProduct,await make("/admin/products","product",getProductFixture({
      title:"Base product",
      tags:[{id:baseTag1.id},{id:baseTag2.id}],
      shipping_profile_id:shippingProfile.id,
    })))
    Object.assign(baseRegion,await make("/admin/regions","region",
      {name:"Test region",currency_code:"USD"}))
    Object.assign(baseCategory,await make("/admin/product-categories","product_category",
      {name:"Test",is_internal:false,is_active:true}))
    assert.ok(baseProduct.variants?.[0]?.id,name+" created no variant to import prices onto")
  }

  // Medusa rolls the database back to its snapshot between cases. Both servers keep their
  // rows here, so each case starts from the state the snapshot restores: the pinned product
  // with its original prices, no extra product and no linked category. The category is
  // dropped and recreated because Admin has no unlink for it, and only the products this
  // suite minted are deleted, leaving the seeded catalog of each server alone.
  async function restore(){
    for (const id of await listProducts()) {
      if (id===baseProduct.id || preexisting.has(id)) continue
      await api.delete("/admin/products/"+id,adminHeaders).catch(()=>{})
    }
    await api.delete("/admin/product-categories/"+baseCategory.id,adminHeaders).catch(()=>{})
    Object.assign(baseCategory,await make("/admin/product-categories","product_category",
      {name:"Test",is_internal:false,is_active:true}))
    await api.post("/admin/products/"+baseProduct.id+"/variants/"+baseProduct.variants[0].id,
      {prices:PINNED_PRICES},adminHeaders).catch(()=>{})
  }

  describe(name+" POST /admin/products/imports",()=>{
    before(async()=>seed())
    beforeEach(async()=>restore())
    cases({api,adminHeaders,fileModule,eventBus,baseCollection,baseType,baseTag1,baseTag3,
      newTag,shippingProfile,baseProduct,baseRegion,baseCategory})
  })
}
