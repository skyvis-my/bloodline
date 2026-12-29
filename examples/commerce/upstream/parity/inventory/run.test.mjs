import {describe,before,beforeEach} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The batch group seeds two shelves through the item route, and every later group starts
// from a shelf the original beforeEach filed. Both servers keep rows between cases, so the
// reset below replays dbUtils.snapshot() for the item, its shelves and the holds on them.
const batched=["should batch update the inventory levels","should batch create the inventory levels",
  "should batch delete the inventory levels when stocked quantity is 0 and force is false",
  "should not delete the inventory levels when stocked quantity is greater than 0 and force is false",
  "should delete the inventory levels when stocked quantity is greater than 0 and force is true"]
const replaced=["should delete an inventory location level and create a new one",
  "should not delete an inventory location level when there is stocked items without force",
  "should successfully add an inventory location"]
const emptied=["should delete an inventory location level without reservations",
  "should fail delete an inventory location level with reservations"]
const stocked=["should update the stocked and incoming quantity for an inventory level",
  "should fail to update a non-existing location level","should fail to update a non-existing inventory_item_id level",
  "should fail to update the location level to negative quantity"]

for (const {api,name,adminHeaders} of directories()) {
  const market=name==="market"
  const inventoryItem1={},stockLocation1={},stockLocation2={},stockLocation3={},shippingProfile={}
  const locationLevel1={},locationLevel2={}
  const shelf=(row)=>row.location_id ?? row.location
  const picked=(rows,location)=>rows.find(row=>shelf(row)===location)

  const createItem=async()=>Object.assign(inventoryItem1,(await api.post("/admin/inventory-items",
    {sku:"12345",origin_country:"UK",hs_code:"hs001",mid_code:"mids",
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
  // A filed level comes back under the item on Medusa and under its own member on the ledger.
  const createLevel=async(location,quantity)=>{
    const {data}=await api.post(`/admin/inventory-items/${inventoryItem1.id}/location-levels`,
      {location_id:location.id,stocked_quantity:quantity},adminHeaders)
    return data.inventory_item?.location_levels?.[0] ?? data.location_level
  }
  // The items the case bodies register themselves, matched on the member they were filed with.
  const filed=["test-sku","test-sku-lb","test item","test desc","test sku"]
  const clear=async()=>{
    const held=await api.get("/admin/reservations",adminHeaders).then(response=>response.data.reservations,()=>[])
    for (const row of held) await api.delete("/admin/reservations/"+row.id,adminHeaders).catch(()=>{})
    await drop(inventoryItem1.id)
    const {data}=await api.get("/admin/inventory-items",adminHeaders)
    for (const row of (data.inventory_items ?? data.products ?? [])) {
      const named=(row.sku ?? row.title ?? row.description ?? "").toLowerCase()
      if (row.id===inventoryItem1.id || !filed.includes(named)) continue
      if (await api.delete("/admin/inventory-items/"+row.id,adminHeaders).then(()=>false,()=>true)) {
        await drop(row.id)
        await api.delete("/admin/inventory-items/"+row.id,adminHeaders).catch(()=>{})
      }
    }
  }

  describe(name+" Admin inventory",()=>{
    before(async()=>{
      for (const [holder,label] of [[stockLocation1,"loc1"],[stockLocation2,"loc2"],[stockLocation3,"loc3"]])
        Object.assign(holder,(await api.post("/admin/stock-locations",{name:label},adminHeaders)).data.stock_location)
      if(!market) Object.assign(shippingProfile,(await api.post("/admin/shipping-profiles",
        {name:"Test",type:"default"},adminHeaders)).data.shipping_profile)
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
      if (emptied.includes(t.name)) await createLevel(stockLocation1,0)
      if (stocked.includes(t.name)) await createLevel(stockLocation1,10)
    })
    cases({api,adminHeaders,inventoryItem1,stockLocation1,stockLocation2,stockLocation3,
      shippingProfile,locationLevel1,locationLevel2})
  })
}
