import {after,beforeEach,describe} from "node:test"
import {expect} from "expect"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const path="/admin/gift-cards"

// Module-level fixtures from the pinned spec, verbatim.
const giftCardPayload = {
  currency_code: "USD",
  value: 1000,
  code: "TEST1",
  line_item_id: "lin_123",
}

const giftCardResponse = {
  id: expect.any(String),
  code: "TEST1",
  currency_code: "USD",
  expires_at: null,
  line_item_id: "lin_123",
  status: "redeemed", // cards are automatically redeemed i.e. SCA is created upon creation
  value: 1000,
}

const read=async route=>(await api.get(route,adminHeaders).catch(()=>({data:{}}))).data
const write=async(method,route,body)=>(await api[method](route,body,adminHeaders)
  .catch(()=>({data:{}}))).data
const fill=(target,value)=>{
  for(const key of Object.keys(target)) delete target[key]
  return Object.assign(target,value??{})
}
for(const {api,name,adminHeaders} of directories()){
  // Every case here issues the pinned code, so each one needs the code to be free when it starts.
  // Medusa restores a snapshot between cases; upstream has no gift card DELETE route to imitate that
  // over HTTP, so this suite is only replayable against a fresh database and says so up front.
  async function seed(note){
    const listed=await read(path+"?code=TEST1")
    if((listed.gift_cards??[]).length!==0) note("the pinned gift card code is already taken")
  }

  async function clear(){}

  describe(name+" Admin gift card issuance",()=>{
    beforeEach(async t=>{
      await clear()
      await seed(message=>t.diagnostic(message))
    })
    after(clear)
    cases({api,adminHeaders,giftCardPayload,giftCardResponse})
  })
}
