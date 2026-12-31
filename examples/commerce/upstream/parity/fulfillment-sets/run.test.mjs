import {describe,before} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for (const {api,name,adminHeaders} of directories()) {
  const fulfillmentSet1 = {}
  describe(name+" Admin fulfillment sets",()=>{
    // The original beforeAll mints the set through the fulfillment module service, since
    // upstream has no HTTP create, and the pinned snapshot restores it for every case.
    // Both servers therefore take the set from the stock-location association route that the
    // service zone cases below already use; that route files the set against the location
    // country, so it has to stay classified as a fulfillment set and not a warehouse.
    before(async()=>{
      const address={address_1:"1 Main Street",country_code:"dk"}
      const {data}=await api.post("/admin/stock-locations",
        {name:"Test location",address},adminHeaders)
      const attached=await api.post(
        `/admin/stock-locations/${data.stock_location.id}/fulfillment-sets?fields=id,*fulfillment_sets`,
        {name:"Test fulfillment set",type:"shipping"},adminHeaders)
      const minted=attached.data.stock_location?.fulfillment_sets?.at(0)
      assert.ok(minted?.id,name+" refused the standing fulfillment set")
      Object.assign(fulfillmentSet1,minted)
    })
    // Every case creates its own location, set and zone, and only the delete case consumes
    // the standing set above, so the run needs no snapshot reset between cases.
    cases({api,adminHeaders,fulfillmentSet1})
  })
}
