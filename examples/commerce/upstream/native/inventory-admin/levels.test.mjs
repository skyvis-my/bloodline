import {before,beforeEach,describe} from "node:test"
import {cases} from "./levels-cases.mjs"
import {listAll} from "./paged.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const [{api,adminHeaders}]=directories()

// Each pinned body either removes or rewrites the shelf it starts on, so the level rows are
// re-filed per case. The listing and update groups need one already stocked, the create group
// needs none, and the reservations group needs a level whose holds can be released again.
const listed=["should list the inventory levels","should list the location levels based on id param constraint"]
const emptied=["should delete an inventory location level without reservations",
  "should fail delete an inventory location level with reservations"]
const stocked=["should update the stocked and incoming quantity for an inventory level",
  "should fail to update a non-existing location level","should fail to update a non-existing inventory_item_id level",
  "should fail to update the location level to negative quantity"]

describe("market inventory location levels",()=>{
  const inventoryItem1={},stockLocation1={},stockLocation2={}
  const locationLevel1={},locationLevel2={},reservation={}
  // A market row answers on both names, so the location handle is read rather than assumed.
  const shelf=(row)=>row.location_id ?? row.location
  const levels=()=>"/admin/inventory-items/"+inventoryItem1.id+"/location-levels"
  const rows=async()=>{
    const {data}=await api.get(levels(),adminHeaders)
    return data.inventory_levels ?? data.location_levels ?? []
  }
  const file=async(location,quantity)=>{
    const {data}=await api.post(levels(),{location_id:location.id,stocked_quantity:quantity},adminHeaders)
    return data.location_level ?? data.inventory_item?.location_levels?.[0]
  }
  const createItem=async()=>{
    const {data}=await api.post("/admin/inventory-items",
      {sku:"level12345",origin_country:"UK",hs_code:"hs001",mid_code:"mids",
        material:"material",weight:300,length:100,height:200,width:150},adminHeaders)
    Object.assign(inventoryItem1,data.inventory_item ?? data.product)
  }
  const clear=async()=>{
    const held=await listAll(api,adminHeaders,"/admin/reservations","reservations").catch(()=>[])
    for(const row of held) await api.delete("/admin/reservations/"+row.id,adminHeaders).catch(()=>{})
    for(const row of await rows()) {
      const path = levels()+"/"+shelf(row)
      if (row.incoming_quantity) await api.post(path,{incoming_quantity:0},adminHeaders)
      await api.delete(path,adminHeaders)
    }
  }

  before(async()=>{
    // Explicit handles keep the create group's ordered listing assertion on shelf order,
    // which a generated sloc_ id would shuffle.
    Object.assign(stockLocation1,(await api.post("/admin/stock-locations",
      {id:"levels-alpha",name:"Levels Alpha",country:"us"},adminHeaders)).data.stock_location)
    Object.assign(stockLocation2,(await api.post("/admin/stock-locations",
      {id:"levels-beta",name:"Levels Beta",country:"us"},adminHeaders)).data.stock_location)
    await createItem().catch(async()=>{
      Object.assign(inventoryItem1,(await api.get("/admin/inventory-items/level12345",adminHeaders)).data.inventory_item)
    })
  })

  beforeEach(async(t)=>{
    await clear()
    if (!(await api.get("/admin/inventory-items/"+inventoryItem1.id,adminHeaders).then(()=>true,()=>false)))
      await createItem()
    if (listed.includes(t.name)) {
      Object.assign(locationLevel1,await file(stockLocation1,10))
      Object.assign(locationLevel2,await file(stockLocation2,15))
    }
    if (emptied.includes(t.name)) await file(stockLocation1,0)
    if (stocked.includes(t.name)) await file(stockLocation1,10)
    Object.assign(reservation,{})
  })

  cases({api,adminHeaders,inventoryItem1,stockLocation1,stockLocation2,
    locationLevel1,locationLevel2,reservation})
})
