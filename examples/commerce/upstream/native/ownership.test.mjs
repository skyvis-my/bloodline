import {describe} from "node:test"
import {cases, fixtures} from "../cart/line-ownership.mjs"
import {directories} from "../currency/currency-fixture.mjs"

const [{api, adminHeaders, storeHeaders}] = directories()
const region = {id: "reg_us"}
const {data: {sales_channel: salesChannel}} = await api.post("/admin/sales-channels", {name:"Ownership retail"}, adminHeaders)
const {data: {api_key: key}} = await api.post("/admin/api-keys",
  {title: "Line ownership fixture", type: "publishable"}, adminHeaders)
await api.post(`/admin/api-keys/${key.id}/sales-channels`, {add: [salesChannel.id]}, adminHeaders)
const products = await fixtures(api, adminHeaders, salesChannel)
const scopedStoreHeaders = {headers: {...storeHeaders.headers, "x-publishable-api-key": key.id}}

describe("native Store line ownership with buy-get repricing", () => {
  cases({api, storeHeaders: scopedStoreHeaders, region, salesChannel, ...products})
})
