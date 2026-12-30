import assert from "node:assert/strict"
import {after, before, describe} from "node:test"
import {directories} from "../currency/currency-fixture.mjs"
import {cases} from "../visibility/channel-errors.mjs"

const [{api: adminApi, adminHeaders, storeHeaders}] = directories()
const api = adminApi.create(storeHeaders)

describe("native Store sales-channel errors", () => {
  const publishableKey1 = {}
  const salesChannel2 = {}
  const channelIds = []
  const createChannel = async name => {
    const {data: {sales_channel}} = await adminApi.post("/admin/sales-channels", {name}, adminHeaders)
    assert.ok(sales_channel.id, "sales-channel setup returned no ID")
    channelIds.push(sales_channel.id)
    return sales_channel
  }

  before(async () => {
    const allowedChannel = await createChannel("Allowed channel")
    Object.assign(salesChannel2, await createChannel("Other channel"))
    const {data: {api_key}} = await adminApi.post("/admin/api-keys",
      {title: "Channel errors", type: "publishable"}, adminHeaders)
    assert.ok(api_key.id, "publishable-key setup returned no handle")
    // Native Commerce accepts the key's public handle in the Store request header.
    publishableKey1.token = api_key.id
    const {data: {api_key: linked}} = await adminApi.post("/admin/api-keys/" + api_key.id + "/sales-channels",
      {add: [allowedChannel.id]}, adminHeaders)
    assert.deepEqual(linked.sales_channels.map(channel => channel.id), [allowedChannel.id])
  })

  after(async () => {
    if (publishableKey1.token) await adminApi.delete("/admin/api-keys/" + publishableKey1.token, adminHeaders)
    for (const id of channelIds) await adminApi.delete("/admin/sales-channels/" + id, adminHeaders)
  })

  cases({api, publishableKey1, salesChannel2})
})
