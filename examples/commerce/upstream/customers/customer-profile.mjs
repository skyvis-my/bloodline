import assert from "node:assert/strict"
import {readFileSync} from "node:fs"
import axios from "axios"
import {compare,timer} from "../paired.mjs"

const fixture=JSON.parse(readFileSync(process.env.FIXTURE))
const stores=[
  {name:"market",baseURL:process.env.MARKET_BASE,headers:{Authorization:"Bearer admin"}},
  {name:"medusa",baseURL:"http://127.0.0.1:18529",auth:{username:fixture.admin,password:""}}
].map(({name,...config})=>({name,api:axios.create({...config,timeout:10000})}))

await compare(stores,async({api},index)=>{
  const email="customer-"+index+"@example.test"
  const {measure,times}=timer()
  const {customer}=await measure("create",()=>api.post("/admin/customers",{email,metadata:{plan:"silver"}}))
  assert.ok(customer.id)
  assert.equal(customer.email,email)
  const path="/admin/customers/"+customer.id
  const updated=await measure("patch",()=>api.post(path,{first_name:"Morgan",metadata:{country:"US"}}))
  assert.deepEqual(updated.customer.metadata,{plan:"silver",country:"US"})
  await measure("address",()=>api.post(path+"/addresses",{first_name:"Morgan",last_name:"Lee",is_default_billing:true}))
  const found=await measure("search",()=>api.get("/admin/customers",{params:{q:email,fields:"*addresses"}}))
  assert.equal(found.count,1)
  assert.equal(found.customers[0].id,customer.id)
  assert.equal(found.customers[0].first_name,"Morgan")
  assert.equal(found.customers[0].addresses.length,1)
  assert.equal(found.customers[0].addresses[0].is_default_billing,true)
  times.total=times.create+times.patch+times.address+times.search
  return times
})
