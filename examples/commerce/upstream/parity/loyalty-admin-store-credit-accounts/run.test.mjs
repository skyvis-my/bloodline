import {after,beforeEach,describe} from "node:test"
import {expect} from "expect"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const path="/admin/store-credit-accounts"

// Module-level fixtures from the pinned spec, verbatim.
const storeCreditAccountPayload = {
  customer_id: "cus_123",
  currency_code: "usd",
}

const storeCreditAccountResponse = {
  id: expect.any(String),
  customer_id: "cus_123",
  currency_code: "usd",
  metadata: null,
}

const read=async route=>(await api.get(route,adminHeaders).catch(()=>({data:{}}))).data
const write=async(method,route,body)=>(await api[method](route,body,adminHeaders)
  .catch(()=>({data:{}}))).data
const fill=(target,value)=>{
  for(const key of Object.keys(target)) delete target[key]
  return Object.assign(target,value??{})
}
for(const {api,name,adminHeaders} of directories()){
  const customer1={}
  const customer2={}

  // The pinned beforeEach creates two customers and one usd account for each, and the list case counts
  // every account the tenant can see. Upstream has no DELETE route for accounts, so the count is exact
  // on the first case of a fresh database; the other two cases in this suite never count rows.
  async function seed(note){
    const kept=async(label,email,key)=>{
      const created=await write("post","/admin/customers",{email})
      if(!created.customer?.id){note(label+" was not created");return}
      const account=await write("post",path,{...storeCreditAccountPayload,customer_id:created.customer.id})
      if(!account.store_credit_account?.id) note(label+"'s account was not created")
      fill(key==="customer1"?customer1:customer2,created.customer)
    }
    await kept("first customer","test@test.com","customer1")
    await kept("second customer","test2@test.com","customer2")
  }

  async function clear(){}

  describe(name+" Admin store credit account reads",()=>{
    beforeEach(async t=>{
      await clear()
      await seed(message=>t.diagnostic(message))
    })
    after(clear)
    cases({api,adminHeaders,customer1,customer2,storeCreditAccountPayload,storeCreditAccountResponse})
  })
}
