import assert from "node:assert/strict"
import {compare,timer} from "../paired.mjs"
import {shopper} from "../customers/shopper.mjs"

const stores=[]
for(const name of ["market","medusa"]) stores.push(await shopper(name,"address@example.test"))

await compare(stores,async({api,options,customer},index)=>{
  const {measure,times}=timer()
  const path="/store/customers/me/addresses"
  const body={first_name:"John",last_name:"Doe",city:"Austin",country_code:"us",
    postal_code:"73301",address_1:index+" Main St",is_default_shipping:true}
  const created=await measure("create",()=>api.post(path,body,options))
  assert.equal(created.customer.id,customer.id)
  assert.equal(created.customer.addresses.length,1)
  const {id}=created.customer.addresses[0]
  assert.ok(id)
  const updated=await measure("update",()=>api.post(path+"/"+id,{city:"Houston",postal_code:"77001"},options))
  assert.equal(updated.customer.addresses[0].city,"Houston")
  assert.equal(updated.customer.addresses[0].address_1,body.address_1)
  const found=await measure("filter",()=>api.get(path+"?city=Houston&country_code=us",options))
  assert.equal(found.count,1)
  assert.equal(found.addresses[0].id,id)
  assert.equal(found.addresses[0].is_default_shipping,true)
  const removed=await measure("remove",()=>api.delete(path+"/"+id,options))
  assert.equal(removed.deleted,true)
  assert.equal(removed.parent.id,customer.id)
  assert.equal(removed.parent.addresses.length,0)
  times.total=times.create+times.update+times.filter+times.remove
  return times
})
