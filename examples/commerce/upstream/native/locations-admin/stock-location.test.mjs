import "../../locations/location-http.test.mjs"
import {beforeEach, describe} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "../../fulfillment/admin-stock-location-providers.mjs"

const [{api, adminHeaders}] = directories()
describe("Native Admin stock location providers", () => {
  const location = {}
  beforeEach(async () => {
    const {data} = await api.post("/admin/stock-locations", {name:"Test location"}, adminHeaders)
    Object.assign(location, data.stock_location)
  })
  cases({api, adminHeaders, location})
})
