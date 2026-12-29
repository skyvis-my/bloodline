import assert from "node:assert/strict"
import {readFileSync} from "node:fs"
import axios from "axios"
import {compare,timer} from "../paired.mjs"

const fixture=JSON.parse(readFileSync(process.env.FIXTURE))
const stores=[]
for(const [name,baseURL,admin] of [
  ["market",process.env.MARKET_BASE,{headers:{Authorization:"Bearer admin"}}],
  ["medusa","http://127.0.0.1:18529",{auth:{username:fixture.admin,password:""}}]
]){
  const api=axios.create({baseURL,timeout:10000})
  const email="benchmark@example.test"
  const customer=(await api.post("/admin/customers",{email},admin)).data.customer.id
  const group=(await api.post("/admin/customer-groups",{name:"Benchmark"},admin)).data.customer_group.id
  stores.push({name,api,admin,customer,group})
}

await compare(stores,async({api,admin,customer,group})=>{
  const path="/admin/customer-groups/"+group+"/customers"
  const query="/admin/customers?groups="+group
  const {measure,times}=timer()
  await measure("add",()=>api.post(path,{add:[customer]},admin))
  const members=await measure("list",()=>api.get(query,admin))
  assert.equal(members.count,1)
  assert.deepEqual(members.customers.map(row=>row.id),[customer])
  await measure("remove",()=>api.post(path,{remove:[customer]},admin))
  const empty=await measure("empty",()=>api.get(query,admin))
  assert.equal(empty.count,0)
  assert.deepEqual(empty.customers,[])
  times.total=times.add+times.list+times.remove+times.empty
  return times
})
