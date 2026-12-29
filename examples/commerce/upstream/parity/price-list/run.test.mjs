import {after,beforeEach,describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const path="/admin/price-lists"

// integration-tests/helpers/fixtures.ts getPricelistFixture, pinned to the upstream commit.
const getPricelistFixture=(overrides)=>({
  title:"Winter sales",
  description:"Winter sale. 25% off selected items.",
  type:"sale",
  status:"active",
  starts_at:"2022-07-01T00:00:00.000Z",
  ends_at:"2022-07-31T00:00:00.000Z",
  prices:[],
  ...overrides,
})

// getProductFixture from the same helper file. Only the variant identity is read
// downstream, but the whole body is sent so a refusal lands on the cases that need it.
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

for(const {api,name,adminHeaders} of directories()){
  const region1={}
  const shippingProfile={}
  const product1={}
  const customerGroup1={}
  const pricelist1={}
  const pricelist2={}
  const pricelist1Prices=[]
  const products=[]

  const read=async route=>(await api.get(route,adminHeaders).catch(()=>({data:{}}))).data
  const write=async(method,route,body)=>(await api[method](route,body,adminHeaders)
    .catch(()=>({data:{}}))).data
  const fill=(target,value)=>{
    for(const key of Object.keys(target)) delete target[key]
    return Object.assign(target,value??{})
  }

  // Medusa restores the beforeAll snapshot between cases. Neither server here can roll
  // back, so every case rebuilds the same graph: one region, product and customer group,
  // pricelist1 with the two quantity tiers, pricelist2 with none. A refused pinned body
  // is named on the case rather than turned into a substitute shape or a shared failure.
  async function seed(note){
    const kept=async(label,key,route,body)=>{
      const row=(await write("post",route,body))[key]
      if(!row?.id) note(label+" was not created")
      return row
    }
    if(!region1.id) fill(region1,await kept("region","region","/admin/regions",
      {name:"Test Region",currency_code:"usd"}))
    if(!shippingProfile.id) fill(shippingProfile,await kept("shipping profile","shipping_profile",
      "/admin/shipping-profiles",{name:"Test",type:"default"}))
    // The cascade case deletes this variant, so the product is recreated rather than reused.
    fill(product1,await kept("product","product","/admin/products",getProductFixture(
      {title:"Test product",shipping_profile_id:shippingProfile.id})))
    if(product1.id) products.push(product1.id)
    if(!customerGroup1.id) fill(customerGroup1,await kept("customer group","customer_group",
      "/admin/customer-groups",{name:"vip-customers",metadata:{data1:"value1"}}))
    const variantId=product1.variants?.[0]?.id
    fill(pricelist1,await kept("price list with two tiers","price_list",path,getPricelistFixture({
      title:"New sale",
      prices:[
        {amount:100,currency_code:"usd",variant_id:variantId,min_quantity:1,max_quantity:100},
        {amount:80,currency_code:"usd",variant_id:variantId,min_quantity:101,max_quantity:500},
      ],
    })))
    pricelist1Prices.length=0
    pricelist1Prices.push(...((await read(path+"/"+pricelist1.id+"/prices")).prices??[]))
    if(pricelist1.id&&!pricelist1Prices.length) note("price list prices were not listed")
    fill(pricelist2,await kept("price list without prices","price_list",path,getPricelistFixture(
      {title:"Another sale",description:"50% off on all items"})))
  }

  // Market answers the list route with both its own rows and the sale documents, so the
  // sweep covers either name before the pinned counts are asserted.
  async function clear(){
    const listed=await read(path)
    const rows=[...(listed.price_lists??[]),...(listed.pricelists??[])]
    for(const {id} of rows) if(id) await api.delete(path+"/"+id,adminHeaders).catch(()=>{})
    while(products.length) await api.delete("/admin/products/"+products.shift(),adminHeaders)
      .catch(()=>{})
  }

  describe(name+" Admin price lists",()=>{
    beforeEach(async t=>{
      await clear()
      await seed(message=>t.diagnostic(message))
    })
    after(clear)
    cases({api,adminHeaders,region1,product1,customerGroup1,pricelist1,pricelist1Prices,
      pricelist2,getPricelistFixture})
  })
}
