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
  // These cases create the account for the fixture customer id themselves. One account per
  // (customer, currency) is the pinned constraint, so the id has to be unused when the suite starts.
  async function seed(note){
    const listed=await read(path+"?customer_id="+storeCreditAccountPayload.customer_id)
    if((listed.store_credit_accounts??[]).length!==0) note("the pinned customer already holds an account")
  }

  async function clear(){}

  describe(name+" Admin store credit account writes",()=>{
    beforeEach(async t=>{
      await clear()
      await seed(message=>t.diagnostic(message))
    })
    after(clear)
    cases({api,adminHeaders,storeCreditAccountPayload,storeCreditAccountResponse})
  })
}
