import {before,describe} from "node:test"
import {bind,cases} from "./reservation-query-cases.mjs"
import {listAll} from "./paged.mjs"
import {directories} from "../../currency/currency-fixture.mjs"
import {searchClient} from "../search-client.mjs"

// Native runner for the reservation-query slice: the GET /admin/reservations list, free-text
// search and operator-filter lane of reservations/admin/reservations.spec.ts, Market only.
// Every body is byte-exact upstream text, so all adaptation lives here.
const [{api,adminHeaders}] = directories()

// Five bodies (contains, both starts_with rows and both ends_with rows) send a literal percent
// wildcard inside description[$ilike]=..., which strict HTTP parsing rejects before the market
// sees it. searchClient encodes those signs as %25 on that one path and passes every other
// pinned URL through untouched, so the bodies keep the upstream strings verbatim.
const client = searchClient(api)

const stockLocation1 = {}, stockLocation2 = {}, inventoryItem1 = {}, inventoryItem2 = {}

const post = async (path,body) => (await api.post("/admin/"+path,body,adminHeaders)).data
// The market answers a stocked item on both Medusa and its own field names, so a shelf is filed
// through the per-item location-levels route the pinned group beforeEach uses.
const shelf = (item,location,stocked_quantity) =>
  api.post(`/admin/inventory-items/${item.id}/location-levels`,
    {location_id:location.id,stocked_quantity},adminHeaders).then((response)=>response.data,()=>undefined)
const item = async (sku,extra) =>
  api.post("/admin/inventory-items",{sku,...extra},adminHeaders)
    .then((response)=>response.data.inventory_item,
      async()=>(await api.get("/admin/inventory-items/"+sku,adminHeaders)).data.inventory_item)
const hold = async (body) => (await api.post("/admin/reservations",body,adminHeaders)).data.reservation

describe("market Admin reservations list, search and filters",()=>{
  before(async()=>{
    // Upstream files two stock locations and two items in the beforeAll. Explicit handles keep
    // them apart from the demo store rows, and the market uses the sku as the item handle, so
    // inventoryItem2.id is "second" and the q=second body selects it through the reservation's
    // own item reference (native/admin/catalog/inventory.sql:229-230,466-469).
    Object.assign(stockLocation1,(await post("stock-locations",{id:"query-alpha",country:"us",name:"loc1"})).stock_location)
    Object.assign(stockLocation2,(await post("stock-locations",{id:"query-beta",country:"us",name:"loc2"})).stock_location)
    Object.assign(inventoryItem1,await item("query12345",{origin_country:"UK",hs_code:"hs001",mid_code:"mids",
      material:"material",weight:300,length:100,height:200,width:150}))
    Object.assign(inventoryItem2,await item("second",{origin_country:"UK",hs_code:"hs001"}))
    // A second stocked shelf is what makes the location filter a selection rather than a tautology.
    await shelf(inventoryItem1,stockLocation2,100)
  })

  // The pinned group beforeEach is replayed for every row: the shared shelves are re-filed and
  // exactly two holds exist, the described one on the second item and the undescribed one on the
  // first, in that order so created_at[$gte] and quantity[$gt] each answer with one row.
  bind(async()=>{
    for(const held of await listAll(api,adminHeaders,"/admin/reservations","reservations")) {
      await api.delete("/admin/reservations/"+held.id,adminHeaders)
    }
    await shelf(inventoryItem1,stockLocation1,100)
    await shelf(inventoryItem2,stockLocation1,100)
    const reservation = await hold({line_item_id:"line-item-id-1",inventory_item_id:inventoryItem1.id,
      location_id:stockLocation1.id,quantity:2})
    const reservation2 = await hold({line_item_id:"line-item-id-2",inventory_item_id:inventoryItem2.id,
      location_id:stockLocation1.id,description:"test description",quantity:1})
    return {reservation,reservation2}
  })

  cases({api:client,adminHeaders,inventoryItem1,inventoryItem2,stockLocation1})
})
