import {describe} from "node:test"
import ranges from "./ranges.json" with {type:"json"}
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for (const {api,name,adminHeaders} of directories()) {
  const market=name==="market"
  const stockLocation1={},inventoryItem1={},inventoryItem2={}
  const reservation={},reservation2={}
  const admin=async(path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data

  const reserve=async({item,quantity,line,description})=>
    (await admin("reservations",{line_item_id:line,inventory_item_id:item.id,
      location_id:stockLocation1.id,quantity,...(description?{description}:{})})).reservation

  Object.assign(stockLocation1,(await admin("stock-locations",{name:"loc1"})).stock_location)
  Object.assign(inventoryItem1,(await admin("inventory-items",market?{sku:"12345"}:
    {sku:"12345",origin_country:"UK",hs_code:"hs001",mid_code:"mids",material:"material",
      weight:300,length:100,height:200,width:150})).inventory_item)
  Object.assign(inventoryItem2,(await admin("inventory-items",market?{sku:"second"}:
    {sku:"second",origin_country:"UK",hs_code:"hs001"})).inventory_item)
  for (const item of [inventoryItem1,inventoryItem2]) {
    await admin("inventory-items/"+item.id+"/location-levels",market
      ?{id:"parity-level-"+item.id,location:stockLocation1.id,available:100,reserved:0}
      :{location_id:stockLocation1.id,stocked_quantity:100})
  }
  // Restore the pinned describe block's fixture before each test. Duplicate
  // titles occur across the create, update and delete groups.
  async function prepare(index) {
    const [,line]=ranges[index]
    const {data}=await api.get("/admin/reservations",adminHeaders)
    for (const row of data.reservations)
      await api.delete("/admin/reservations/"+row.id,adminHeaders)
    if (line<129) return
    if (line<257) {
      const held=await reserve({item:inventoryItem1,quantity:1,
        line:"line-item-id-1",description:"test description"})
      return held.id
    }
    Object.assign(reservation,await reserve({item:inventoryItem1,quantity:2,line:"line-item-id-1"}))
    Object.assign(reservation2,await reserve({item:inventoryItem2,quantity:1,
      line:"line-item-id-2",description:"test description"}))
  }
  describe(name+" Admin reservations",()=>{
    cases({api,adminHeaders,stockLocation1,inventoryItem1,inventoryItem2,
      reservation,reservation2,prepare})
  })
}
