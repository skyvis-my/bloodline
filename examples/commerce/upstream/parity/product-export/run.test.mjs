import {describe,beforeEach,afterEach} from "node:test"
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {readFile,rm} from "node:fs/promises"
import {fileURLToPath} from "node:url"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// integration-tests/helpers/fixtures.ts getProductFixture, pinned to the upstream commit. The
// exported columns come straight out of these bodies, so the whole default body is sent.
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

// The pinned suite decodes the exported file with json-2-csv csv2json, whose default parseValue
// is JSON.parse on every field. That package is not a dependency of this harness and adding it
// would edit the shared upstream/package.json, so this keeps the same RFC 4180 splitting and the
// same JSON.parse-with-string-fallback typing, including "" staying "" and true becoming true.
const typed=(value)=>{
  try { return JSON.parse(value) } catch { return value }
}
function csv2json(text){
  const rows=[]
  let row=[],value="",quoted=false,at=0
  while(at<text.length){
    const char=text[at]
    if(quoted){
      if(char!=="\""){value+=char;at++;continue}
      if(text[at+1]==="\""){value+="\"";at+=2;continue}
      quoted=false;at++;continue
    }
    if(char==="\""&&value===""){quoted=true;at++;continue}
    if(char===","){row.push(value);value="";at++;continue}
    if(char==="\r"){at++;continue}
    if(char==="\n"){row.push(value);rows.push(row);row=[];value="";at++;continue}
    value+=char;at++
  }
  if(value!==""||row.length){row.push(value);rows.push(row)}
  const header=rows.shift()??[]
  return rows.map((fields)=>Object.fromEntries(header.map((name,index)=>[name,typed(fields[index]??"")])))
}

// Upstream getCSVContents maps the notification file URL onto local disk, removes the file and
// replaces every id and timestamp column so the pinned assertions stay value independent. The
// disposable Medusa serves files through @medusajs/file-local, whose default upload_dir is
// <cwd>/static with backend_url http://localhost:9000/static, so the same prefix swap points at
// that server's own static directory instead of the temporary directory the Jest run used.
const work=fileURLToPath(new URL("../../../",import.meta.url))
const getCSVContents=async(filePath)=>{
  const asLocalPath=filePath.replace("http://localhost:9000",work+"medusa")
  const fileContent=await readFile(asLocalPath,{encoding:"utf-8"})
  await rm(asLocalPath,{force:true})
  return csv2json(fileContent).map((row)=>{
    const rowCopy={...row}
    for(const col of Object.keys(rowCopy)){
      if(col.includes("Updated At")||col.includes("Created At")||col.includes("Deleted At")){
        rowCopy[col]="<DateTime>"
      }
      if(col.includes("Id")||col.startsWith("Product Category ")){
        rowCopy[col]="<ID>"
      }
    }
    return rowCopy
  })
}

// The original suite blocks on the in-process event bus until the notification subscriber of
// export-products finishes. Both servers here are separate processes reached over Admin HTTP,
// so the wait observes the row that subscriber writes instead: the Admin feed gains exactly the
// export notification. A server whose subscriber never runs fails the case after the budget
// rather than hanging, and the feed is emptied before every case so a row can only be this one.
const BUDGET=20000
const Modules={NOTIFICATION:"notification"}
const CommonEvents={CREATED:"created"}
const TestEventUtils={
  waitSubscribersExecution(event,bus){
    assert.equal(event,Modules.NOTIFICATION+".notification."+CommonEvents.CREATED,
      "the fixture can only observe the notification created subscriber")
    return bus.wait()
  },
}

for(const {api,name,adminHeaders} of directories()){
  const market=name==="market"
  const baseProduct={},proposedProduct={},baseRegion={},baseCollection={},publishedCollection={}
  const shippingProfile={},baseType={},baseCategory={},baseTag1={},baseTag2={},newTag={}
  const created=[]
  const empty=(row)=>{
    for(const key of Object.keys(row)) delete row[key]
  }
  const eventBus={
    async wait(){
      const started=Date.now()
      for(;;){
        const {data}=await api.get("/admin/notifications",adminHeaders).catch(()=>({data:{}}))
        if(data.notifications?.length) return
        if(Date.now()-started>BUDGET) assert.fail(name+" recorded no product export notification")
        await new Promise((resolve)=>setTimeout(resolve,250))
      }
    },
  }
  // Each setup sends the pinned request body, so a server that refuses it fails the case
  // instead of being fed a substitute shape. Admin answers a category create with its own
  // record key, which is the only envelope field these two servers disagree on.
  const create=async(path,body,target,...keys)=>{
    const {data}=await api.post(path,body,adminHeaders)
    const row=keys.map((key)=>data[key]).find((record)=>record?.id)
    assert.ok(row?.id,name+" refused "+JSON.stringify(body))
    if(target){empty(target);Object.assign(target,row)}
    return row
  }
  // Medusa restores its database snapshot between cases. Neither server here can roll back, so
  // the runner recreates every beforeAll record per case and empties the Admin feed with the
  // same disposable-database access parity/notification uses.
  const purge=()=>{
    execFileSync("psql",["-Xq","-v","ON_ERROR_STOP=1",...(market?[]:["-d","medusa"]),
      "-c",market?"DELETE FROM market.notifications":"DELETE FROM public.notification"])
  }
  async function cleanup(){
    while(created.length) await api.delete(created.pop(),adminHeaders).catch(()=>{})
    purge()
  }
  const seed=async()=>{
    await create("/admin/regions",{name:"Test region",currency_code:"USD"},baseRegion,"region")
    await create("/admin/collections",{title:"base-collection"},baseCollection,"collection")
    await create("/admin/collections",{title:"proposed-collection"},publishedCollection,"collection")
    await create("/admin/shipping-profiles",{name:"Test",type:"default"},shippingProfile,"shipping_profile")
    await create("/admin/product-types",{value:"test-type"},baseType,"product_type")
    await create("/admin/product-categories",{name:"Test",is_internal:false,is_active:true},
      baseCategory,"product_category","category")
    await create("/admin/product-tags",{value:"tag-123"},baseTag1,"product_tag")
    await create("/admin/product-tags",{value:"tag-456"},baseTag2,"product_tag")
    await create("/admin/product-tags",{value:"new-tag"},newTag,"product_tag")
    await create("/admin/products",getProductFixture({
      title:"Base product",
      description:"test-product-description\ntest line 2",
      shipping_profile_id:shippingProfile.id,
      collection_id:baseCollection.id,
      type_id:baseType.id,
      categories:[{id:baseCategory.id}],
      tags:[{id:baseTag1.id},{id:baseTag2.id}],
      variants:[
        {
          title:"Test variant",
          prices:[
            {currency_code:"usd",amount:100},
            {currency_code:"eur",amount:45},
            {currency_code:"dkk",amount:30},
          ],
          options:{size:"large",color:"green"},
        },
        {
          title:"Test variant 2",
          prices:[
            {currency_code:"usd",amount:200},
            {currency_code:"eur",amount:65},
            {currency_code:"dkk",amount:50},
          ],
          options:{size:"small",color:"green"},
        },
      ],
    }),baseProduct,"product")
    await create("/admin/products",getProductFixture({
      title:"Proposed product",
      status:"proposed",
      tags:[{id:newTag.id}],
      type_id:baseType.id,
      shipping_profile_id:shippingProfile.id,
    }),proposedProduct,"product")
  }
  // Both the setup and the cases create records through api.post, so the deletion list is
  // collected from the responses in creation order and unwound last-created-first.
  api.interceptors.response.use((response)=>{
    if(response.config.method!=="post") return response
    for(const [path,key] of [["/admin/products","product"],["/admin/sales-channels","sales_channel"],
      ["/admin/regions","region"],["/admin/collections","collection"],
      ["/admin/shipping-profiles","shipping_profile"],["/admin/product-types","product_type"],
      ["/admin/product-categories","product_category"],["/admin/product-tags","product_tag"]]){
      const id=response.data[key]?.id ?? response.data.category?.id
      if(response.config.url===path&&id) created.push(path+"/"+id)
    }
    return response
  })
  describe(name+" Admin product export",()=>{
    beforeEach(async()=>{
      await cleanup()
      await seed()
    })
    afterEach(()=>cleanup())
    cases({api,adminHeaders,baseProduct,proposedProduct,baseRegion,baseTag1,baseTag2,
      shippingProfile,Modules,CommonEvents,TestEventUtils,eventBus,getCSVContents,getProductFixture})
  })
}
