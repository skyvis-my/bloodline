import {describe,beforeEach,afterEach} from "node:test"
import {expect} from "expect"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const products = ["should add products to a sales channel","should remove products from a sales channel"]
const scoped = ["list sales channels from the publishable api key with free text search filter"]

for(const {name,api,adminHeaders} of directories()){
  const market = name==="market"
  const salesChannel1={},salesChannel2={},product={},pubKey1={}
  const channels=[]
  let listed
  const channel=async(title,description)=>{
    const body={name:title,description}
    const {data}=await api.post("/admin/sales-channels",body,adminHeaders)
    const row=data.sales_channel??data.channel
    channels.push(row.id)
    return row
  }
  describe(name+" Admin sales channels",()=>{
    beforeEach(async t=>{
      expect.setState({assertionCalls:0,expectedAssertionsNumber:null})
      Object.assign(salesChannel1,await channel("test name","test description"))
      Object.assign(salesChannel2,await channel("test name 2","test description 2"))
      if(products.includes(t.name) && !listed){
        const profile=market?{}:{shipping_profile_id:(await api.post("/admin/shipping-profiles",
          {name:"Test",type:"default"},adminHeaders)).data.shipping_profile.id}
        listed=(await api.post("/admin/products",{
          title:"test name",options:[{title:"size",values:["large"]}],
          ...(!market?profile:{status:"draft",sales_channels:[],variants:[
            {title:"large",options:{size:"large"},manage_inventory:false,
             prices:[{currency_code:"usd",amount:25}]}]})
        },adminHeaders)).data.product
      }
      Object.assign(product,listed)
      if(scoped.includes(t.name)){
        Object.assign(pubKey1,(await api.post("/admin/api-keys",
          {title:"sample key",type:"publishable"},adminHeaders)).data.api_key)
        await api.post(`/admin/api-keys/${pubKey1.id}/sales-channels`,
          {add:[salesChannel1.id,salesChannel2.id]},adminHeaders)
      }
    })
    afterEach(async()=>{
      const failures=expect.extractExpectedAssertionsErrors()
      while(channels.length){
        const error=await api.delete("/admin/sales-channels/"+channels.pop(),adminHeaders).catch(e=>e)
        if(error instanceof Error && !(error.response?.status<500)) throw error
      }
      if(failures.length) throw failures[0].error
    })
    cases({api,adminHeaders,salesChannel1,salesChannel2,product,pubKey1})
  })
}
