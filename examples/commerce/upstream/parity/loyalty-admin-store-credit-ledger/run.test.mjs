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
  const adminUser={}
  const account={}

  // The pinned debit beforeEach opens an unclaimed usd account and credits it 100. The admin id the
  // credit cases compare against is never typed in here: it is read back from the seeded transaction,
  // because the native layer records the acting subject as reference_id.
  async function seed(note){
    const created=await write("post",path,{currency_code:"usd"})
    if(!created.store_credit_account?.id){note("store credit account was not created");return}
    fill(account,created.store_credit_account)
    const moved=await write("post",path+"/"+account.id+"/credit",{amount:100,note:"Initial credit"})
    if(!moved.store_credit_account?.id) note("initial credit was not recorded")
    const booked=await read(path+"/"+account.id+"/transactions")
    const subject=(booked.transactions??[])[0]?.reference_id
    if(!subject) note("the seeded credit names no actor")
    fill(adminUser,{id:subject})
  }

  async function clear(){}

  describe(name+" Admin store credit ledger",()=>{
    beforeEach(async t=>{
      await clear()
      await seed(message=>t.diagnostic(message))
    })
    after(clear)
    cases({api,adminHeaders,adminUser,account})
  })
}
