import {describe,before} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for (const {api,name,adminHeaders} of directories()) {
  const fulfillmentSet1 = {}
  describe(name+" Admin fulfillment sets",()=>{
    // The original beforeAll mints the set through the fulfillment module service, since
    // upstream has no HTTP create, and the pinned snapshot restores it for every case.
    // Market refuses the pickup type and files the set against the location country that
    // only an address carries, so both servers take a shipping set from the stock-location
    // association route that the service zone cases below already use.
    before(async()=>{
      const address={address_1:"1 Main Street",country_code:"dk"}
      const {data}=await api.post("/admin/stock-locations",
        {name:"Test location",address},adminHeaders)
      const attached=await api.post(
        `/admin/stock-locations/${data.stock_location.id}/fulfillment-sets?fields=id,*fulfillment_sets`,
        {name:"Test fulfillment set",type:"shipping"},adminHeaders)
      Object.assign(fulfillmentSet1,attached.data.stock_location.fulfillment_sets[0])
    })
    // Every case creates its own location, set and zone, and only the delete case consumes
    // the standing set above, so the run needs no snapshot reset between cases.
    cases({api,adminHeaders,fulfillmentSet1})
  })
}
