import assert from "node:assert/strict"
import {readFileSync} from "node:fs"
import axios from "axios"
import {compare,timer} from "../paired.mjs"
import {preparePrices} from "./tier-fixture.mjs"

const fixture=JSON.parse(readFileSync(process.env.FIXTURE))
const stores=[]
for (const [name,baseURL,admin,headers] of [
  ["Market",process.env.MARKET_BASE,{headers:{Authorization:"Bearer admin"}},{Authorization:"Bearer alice"}],
  ["Medusa","http://127.0.0.1:18529",{auth:{username:fixture.admin,password:""}},{"x-publishable-api-key":fixture.key}]
]) {
  const api=axios.create({baseURL,timeout:10000})
  const {saleId,create}=await preparePrices(name,api,admin,{headers},fixture)
  stores.push({name:name.toLowerCase(),api,headers,saleId,create})
}

await compare(stores,async ({api,headers,saleId,create})=>{
  const path="/store/carts/"+(await create()).id+"/line-items"
  const body={variant_id:saleId,quantity:1}
  const {data:{cart}}=await api.post(path,body,{headers})
  const line=path+"/"+cart.items[0].id
  const {measure,times}=timer()
  for(const [operation,quantity,unit] of [["merge",3,3799],["volume",5,3599],["restore",2,4000]]) {
    const {cart:updated}=await measure(operation,()=>operation==="merge"?
      api.post(path,{...body,quantity:2},{headers}):api.post(line,{quantity},{headers}))
    assert.equal(updated.items.length,1)
    const [item]=updated.items
    assert.equal(item.id,cart.items[0].id)
    assert.equal(item.quantity,quantity)
    assert.equal(item.unit_price,unit)
    assert.equal(item.compare_at_unit_price,quantity===2?null:4000)
    assert.equal(updated.total,unit*quantity)
  }
  times.total=times.merge+times.volume+times.restore
  return times
})
