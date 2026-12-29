import {before,describe} from "node:test"
import {directories} from "../currency/currency-fixture.mjs"
import {cases} from "./inventory-levels.mjs"

for (const {api,name,adminHeaders} of directories()) {
  describe(name+" inventory location levels",()=>{
    const inventoryItem1={}, stockLocation1={}, stockLocation2={}
    const post=async(path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data
    before(async()=>{
      const sku="level-filter"
      if (name==="market") {
        await post("inventory-items",{id:sku,title:sku,unit_price:100,stock:0})
        inventoryItem1.id=sku
      } else Object.assign(inventoryItem1,(await post("inventory-items",{sku})).inventory_item)
      for (const [location,quantity] of [[stockLocation1,10],[stockLocation2,15]]) {
        Object.assign(location,(await post("stock-locations",{name:"Level "+quantity})).stock_location)
        await post("inventory-items/"+inventoryItem1.id+"/location-levels",name==="market"
          ? {id:"level-"+quantity,location:location.id,available:quantity,reserved:0}
          : {location_id:location.id,stocked_quantity:quantity})
      }
    })
    cases({api,adminHeaders,inventoryItem1,stockLocation1,stockLocation2})
  })
}
