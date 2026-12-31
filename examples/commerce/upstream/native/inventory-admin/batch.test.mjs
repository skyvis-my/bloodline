import assert from "node:assert/strict"
import {describe, before, beforeEach, it} from "node:test"
import {cases} from "./batch-cases.mjs"
import {listAll} from "./paged.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The cross-item group seeds two shelves through the item route and the per-item group starts
// from one shelf, so every case resets the item's levels and the holds on them first, the way
// the parity runner replays dbUtils.snapshot(). Batch cases read starting quantities, so a
// leftover row from the previous case changes the verdict rather than just the row count.
const batched=["should batch update the inventory levels","should batch create the inventory levels",
  "should batch delete the inventory levels when stocked quantity is 0 and force is false",
  "should not delete the inventory levels when stocked quantity is greater than 0 and force is false",
  "should delete the inventory levels when stocked quantity is greater than 0 and force is true"]
const replaced=["should delete an inventory location level and create a new one",
  "should not delete an inventory location level when there is stocked items without force",
  "should successfully add an inventory location"]

const [{api, adminHeaders}] = directories()
const inventoryItem1={},stockLocation1={},stockLocation2={},stockLocation3={}
const locationLevel1={},locationLevel2={}
// The market files a shelf under its own member and names the location with both keys.
const shelf=(row)=>row.location_id ?? row.location
const picked=(rows,location)=>rows.find(row=>shelf(row)===location)

const createItem=async()=>Object.assign(inventoryItem1,(await api.post("/admin/inventory-items",
  {sku:"batch12345",origin_country:"UK",hs_code:"hs001",mid_code:"mids",
    material:"material",weight:300,length:100,height:200,width:150},adminHeaders)).data.inventory_item)
const listed=async(item)=>{
  const data=await api.get(`/admin/inventory-items/${item}/location-levels`,adminHeaders)
    .then(response=>response.data,error=>{
      if (error.response?.status===404) return {}
      throw error
    })
  return data.inventory_levels ?? data.location_levels ?? []
}
const drop=async(item)=>{
  const rows=await listed(item)
  if (!rows.length) return
  const ids=rows.map(row=>row.id)
  await api.post(`/admin/inventory-items/${item}/location-levels/batch`,
    {delete:ids,force:true},adminHeaders).catch(()=>{})
  for (const row of await listed(item))
    await api.delete(`/admin/inventory-items/${item}/location-levels/${shelf(row)}`,adminHeaders).catch(()=>{})
}
const createLevel=async(location,quantity)=>{
  const {data}=await api.post(`/admin/inventory-items/${inventoryItem1.id}/location-levels`,
    {location_id:location.id,stocked_quantity:quantity},adminHeaders)
  return data.inventory_item?.location_levels?.[0] ?? data.location_level
}
const clear=async()=>{
  const held=await listAll(api,adminHeaders,"/admin/reservations","reservations").catch(()=>[])
  for (const row of held) await api.delete("/admin/reservations/"+row.id,adminHeaders).catch(()=>{})
  await drop(inventoryItem1.id)
}

describe("native Admin inventory batch",()=>{
  before(async()=>{
    // Upstream's replacement request names this location literally.
    await api.post("/admin/stock-locations",{id:"location_2",name:"Replacement shelf",country:"us"},adminHeaders)
    for (const [holder,label] of [[stockLocation1,"loc1"],[stockLocation2,"loc2"],[stockLocation3,"loc3"]])
      Object.assign(holder,(await api.post("/admin/stock-locations",{name:label},adminHeaders)).data.stock_location)
    await createItem()
  })
  beforeEach(async t=>{
    await clear()
    const kept=await api.get("/admin/inventory-items/"+inventoryItem1.id,adminHeaders)
      .then(response=>response.data,()=>null)
    if (!(kept?.inventory_item ?? kept?.product)) await createItem()
    if (batched.includes(t.name)) {
      const {data}=await api.post(`/admin/inventory-items/${inventoryItem1.id}/location-levels/batch`,
        {create:[{location_id:stockLocation1.id,stocked_quantity:0},
          {location_id:stockLocation2.id,stocked_quantity:10}]},adminHeaders)
      Object.assign(locationLevel1,picked(data.created,stockLocation1.id))
      Object.assign(locationLevel2,picked(data.created,stockLocation2.id))
    }
    if (replaced.includes(t.name)) Object.assign(locationLevel1,await createLevel(stockLocation1,0))
  })
  // HTTP portion of inventory.spec.ts:286-317. The service spy is Medusa-specific.
  it("returns three empty result sets for a cross-item batch with no work", async () => {
    const {status, data} = await api.post("/admin/inventory-items/location-levels/batch",
      {update: [], create: [], delete: []}, adminHeaders)
    assert.equal(status, 200)
    for (const key of ["created", "updated", "deleted"]) assert.deepEqual(data[key], [], key)
  })
  cases({api,adminHeaders,inventoryItem1,stockLocation1,stockLocation2,stockLocation3,
    locationLevel1,locationLevel2})
})
