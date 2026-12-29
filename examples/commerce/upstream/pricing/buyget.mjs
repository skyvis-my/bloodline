import assert from "node:assert/strict"
import {readFileSync} from "node:fs"
import axios from "axios"
import {fixtures} from "../cart/line-ownership.mjs"
import {compare,timer} from "../paired.mjs"

const fixture = JSON.parse(readFileSync(process.env.FIXTURE))
const stores = []
for (const [name,baseURL,admin,headers,channel] of [
  ["market",process.env.MARKET_BASE,{headers:{Authorization:"Bearer admin"}},
    {Authorization:"Bearer alice"},"retail"],
  ["medusa","http://127.0.0.1:18529",{auth:{username:fixture.admin,password:""}},
    {"x-publishable-api-key":fixture.key},fixture.retail]
]) {
  const api = axios.create({baseURL,timeout:10000})
  const region = name==="medusa" ? fixture.region :
    (await api.post("/admin/regions",{name:"United States",currency_code:"usd"},admin)).data.region.id
  const {qualifier,gift} = await fixtures(api,admin,{id:channel})
  stores.push({name,api,headers,qualifier,gift,input:{
    region_id:region,sales_channel_id:channel,email:"shopper@test.com",
    items:[qualifier,gift].map(p=>({variant_id:p.variants[0].id,quantity:1}))
  }})
}

await compare(stores,async ({api,headers,qualifier,gift,input})=>{
  const {measure,times} = timer()
  const {cart} = await measure("create",()=>api.post("/store/carts",input,{headers}))
  assert.equal(cart.items.length,2)
  assert.equal(cart.total,100)
  const line = cart.items.find(i=>i.product_id===qualifier.id)
  assert.ok(line?.id)
  const path = "/store/carts/"+cart.id
  const {parent} = await measure("remove",()=>api.delete(path+"/line-items/"+line.id,{headers}))
  const read = await measure("retrieve",()=>api.get(path,{headers}))
  for (const current of [parent,read.cart]) {
    assert.equal(current.id,cart.id)
    assert.equal(current.items.length,1)
    assert.equal(current.items[0].product_id,gift.id)
    assert.equal(current.total,100)
  }
  times.total = times.create + times.remove + times.retrieve
  return times
})
