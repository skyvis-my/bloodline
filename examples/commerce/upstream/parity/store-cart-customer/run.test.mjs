import {beforeEach,describe,it} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for(const {name,api,adminHeaders} of directories()){
  if(name!=="market") continue
  const admin=async(path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data
  const {api_key:key}=await admin("api-keys",{title:"Link cart",type:"publishable"})
  await admin("api-keys/"+key.id+"/sales-channels",{add:["retail"]})
  const storeHeaders={headers:{"x-publishable-api-key":key.id}}
  const actor=who=>({headers:{...storeHeaders.headers,Authorization:"Bearer "+who}})
  const storeHeadersWithCustomer=actor("alice")
  const {data:{customer}}=await api.get("/store/customers/me",storeHeadersWithCustomer)
  const {product}=await admin("products",{
    title:"Satchel",status:"published",sales_channels:[{id:"retail"}],
    options:[{title:"Size",values:["S"]}],
    variants:[{title:"Small",options:{Size:"S"},manage_inventory:false,prices:[{currency_code:"usd",amount:1000}]}],
  })
  const cart={}
  describe("Store cart customer",()=>{
    beforeEach(async()=>{
      // Native carts bind to the session subject independently of the customer link.
      const {data}=await api.post("/store/carts",{currency_code:"usd",region_id:"reg_us",sales_channel_id:"retail",
        items:[{variant_id:product.variants[0].id,quantity:1}]},storeHeadersWithCustomer)
      assert.equal(data.cart.customer,null)
      Object.assign(cart,data.cart)
    })
    cases({api,cart,customer,storeHeaders,storeHeadersWithCustomer})
    it("keeps an unlinked cart private and advances its version only on first link",async()=>{
      const path="/store/carts/"+cart.id+"/customer"
      await api.post(path,{}, {...actor("bob"),validateStatus:s=>s===404})
      const link=async()=>(await api.post(path,{},storeHeadersWithCustomer)).data.cart
      const first=await link()
      assert.equal(first.version,cart.version+1)
      assert.equal((await link()).version,first.version)
    })
  })
}
