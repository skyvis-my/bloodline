import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import {timer,compare} from "../paired.mjs"
import axios from "axios"

const fixture = JSON.parse(readFileSync(process.env.FIXTURE))
const market = axios.create({baseURL:process.env.MARKET_BASE,timeout:5000,
  headers:{Authorization:"Bearer admin"}})
const medusa = axios.create({baseURL:"http://127.0.0.1:18529",timeout:5000,
  auth:{username:fixture.admin,password:""}})
const titles = ["test-product","test-product1"]
const ids = ["collection-a","collection-b"]
for (const [index,id] of ids.entries()) {
  await market.post("/admin/products",{id,title:titles[index],unit_price:100,stock:1})
}
const stores = [
  {name:"market",client:market,products:ids},
  {name:"medusa",client:medusa,products:fixture.products.map(product => product.id)}
]
const path = "/admin/collections"
const fields = "?fields=*products"
async function journey({client,products}, serial) {
  const {times,measure} = timer()
  const title = "season-"+serial
  const created = (await measure("create",()=>client.post(path,
    {title,handle:title,external_id:title}))).collection
  assert.ok(created.id)
  assert.equal(created.handle,title)
  const target = path+"/"+created.id
  const links = target+"/products"+fields
  const attached = await measure("attach",()=>client.post(links,{add:products}))
  const renamed = await measure("rename",()=>client.post(target+fields,{title:title+"-new"}))
  const read = await measure("read",()=>client.get(target+fields))
  for (const {collection} of [attached,renamed,read]) {
    assert.equal(collection.id,created.id)
    assert.deepEqual(collection.products.map(p=>p.title).sort(),titles)
    assert.ok(collection.products.every(p=>p.collection_id===created.id))
  }
  assert.equal(read.collection.title,title+"-new")
  assert.equal(read.collection.external_id,title)
  const empty = await measure("detach",()=>client.post(links,{remove:products}))
  assert.deepEqual(empty.collection.products,[])
  const deleted = await measure("delete",()=>client.delete(target))
  assert.deepEqual(deleted,{id:created.id,object:"collection",deleted:true})
  const missing = await client.get(target)
  assert.equal(missing.status,200)
  assert.deepEqual(missing.data,{})
  times.total = Object.values(times).reduce((a,b)=>a+b,0)
  return times
}

await compare(stores,journey)
