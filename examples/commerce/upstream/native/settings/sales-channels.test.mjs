// Sales channels as Admin settings on the native (Bloodline) server, market-only.
//
// Slice sales-channels. Thirteen pinned upstream bodies from Medusa v2.25.6
// (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9), integration-tests/http/__tests__/
// sales-channel/admin/sales-channel.spec.ts, run against directories() index 0 only; the
// reference Medusa server is never contacted. sales-channels.ranges.json records the ranges
// and source-check.mjs verifies the pinned text.
//
// Native-versus-upstream adaptations, all in the fixture chain ported from
// ../parity/sales-channel/run.test.mjs:
// - Only the market directory is taken, so the per-directory loop and its `market` branches
//   collapse into the market branch: the fixture product is filed draft, with an explicit empty
//   sales_channels list, one variant carrying manage_inventory false and a usd price, and no
//   shipping profile, because the seeded demo catalog already carries prices and stock.
// - The pinned create/list/detail routes answer with both `sales_channel` and `channel` on Market
//   (examples/commerce/admin/channels/channels.blood), so setup reads either key.
// - Upstream's beforeAll seeds an empty channel table plus one default channel. Market mints no
//   channel with a store (examples/commerce/admin/channels/stores.blood only stores the id it is
//   handed) and the contract database also carries the seeded demo channels and other suites'
//   leftovers, so the table-wide count body is pinned out and restated below against a captured
//   baseline. Every row this file creates - including the rows the pinned bodies create inside
//   their own bodies - is recorded from the create reply and deleted by ID.
// - The default-channel delete guard (spec 252-278) stays unpinned too: Market retires a channel
//   that a store points at instead of refusing it, so there is no Medusa message to contract
//   against from HTTP. It is reported as a gap rather than asserted as native behaviour.
// - Publishable key scoping follows ../native/channel-errors.test.mjs: the returned api_key.id is
//   the token, and channel links go through POST /admin/api-keys/{id}/sales-channels with add.
//   That slice stays Store-facing (two 400 cases on /store/products); this one is the Admin
//   channel contract, and its key-scoped listing body is not repeated here.
import {after, afterEach, before, beforeEach, describe, it} from "node:test"
import assert from "node:assert/strict"
import {expect} from "expect"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./sales-channels-cases.mjs"

const [{api, adminHeaders}] = directories()
const created = []
const salesChannel1 = {}
const salesChannel2 = {}
const product = {}
const pubKey1 = {}

// The pinned bodies create their own rows inside their own bodies. Recording the create replies
// is the only way to delete exactly those IDs and nothing the demo seed owns.
const filed = {
  "/admin/sales-channels": data => data.sales_channel ?? data.channel,
  "/admin/stock-locations": data => data.stock_location,
  "/admin/products": data => data.product,
  "/admin/api-keys": data => data.api_key
}
const record = response => {
  const path = response.config.url ?? ""
  const row = filed[path]?.(response.data)
  if (row?.id) created.push(path + "/" + row.id)
  return response
}

const read = async (path, key) => (await api.get(path, adminHeaders)).data[key]
const listing = async path => (await read(path, "sales_channels")).map(row => row.id)
const channelsAt = async path => (await read(path, "stock_location")).sales_channels.map(row => row.id)
const productChannels = async id => (await read(`/admin/products/${id}?fields=*sales_channels`,
  "product")).sales_channels.map(row => row.id)

async function drain() {
  while (created.length) {
    const error = await api.delete(created.pop(), adminHeaders).catch(e => e)
    if (error instanceof Error && !(error.response?.status < 500)) throw error
  }
}

// Creation order follows the upstream spec: the two channels, then the product, then the
// publishable key and its channel link.
const channel = async (name, description) => {
  const {data} = await api.post("/admin/sales-channels", {name, description}, adminHeaders)
  const row = data.sales_channel ?? data.channel
  assert.ok(row?.id, "sales-channel setup returned no ID")
  return row
}
async function fileProduct() {
  const {data} = await api.post("/admin/products", {
    title: "test name",
    options: [{title: "size", values: ["large"]}],
    status: "draft",
    sales_channels: [],
    variants: [{title: "large", options: {size: "large"}, manage_inventory: false,
      prices: [{currency_code: "usd", amount: 25}]}]
  }, adminHeaders)
  assert.ok(data.product?.id, "product setup returned no ID")
  return data.product
}
async function fileKey(channels) {
  const {data} = await api.post("/admin/api-keys", {title: "sample key", type: "publishable"},
    adminHeaders)
  assert.ok(data.api_key?.id, "publishable-key setup returned no handle")
  const {data: keyed} = await api.post("/admin/api-keys/" + data.api_key.id + "/sales-channels",
    {add: channels}, adminHeaders)
  assert.deepEqual(keyed.api_key.sales_channels.map(row => row.id).sort(), [...channels].sort())
  return data.api_key
}

describe("native Admin sales channel settings", () => {
  const needsProduct = ["should add products to a sales channel",
    "should remove products from a sales channel",
    "keeps product membership and the description through a channel rename"]
  const needsKey = ["list sales channels from the publishable api key with free text search filter"]
  let observer

  before(() => {
    observer = api.interceptors.response.use(record, error => Promise.reject(error))
  })
  beforeEach(async t => {
    expect.setState({assertionCalls: 0, expectedAssertionsNumber: null})
    Object.assign(salesChannel1, await channel("test name", "test description"))
    Object.assign(salesChannel2, await channel("test name 2", "test description 2"))
    if (needsProduct.includes(t.name)) Object.assign(product, await fileProduct())
    if (needsKey.includes(t.name)) {
      Object.assign(pubKey1, await fileKey([salesChannel1.id, salesChannel2.id]))
    }
  })
  afterEach(() => drain())
  after(() => {
    api.interceptors.response.eject(observer)
    return drain()
  })

  describe("pinned sales-channel admin contract", () => {
    cases({api, adminHeaders, salesChannel1, salesChannel2, product, pubKey1})
  })

  describe("market list and link settings", () => {
    it("counts, windows and filters the settings list against its own baseline", async () => {
      const {data: standing} = await api.get("/admin/sales-channels", adminHeaders)
      expect(standing.limit).toEqual(20)
      expect(standing.offset).toEqual(0)
      const marker = await channel("Settings window marker", "settings pagination probe")

      const {data: widened} = await api.get("/admin/sales-channels", adminHeaders)
      expect(widened.count).toEqual(standing.count + 1)
      expect(widened.sales_channels.map(row => row.id)).toContain(marker.id)

      const {data: named} = await api.get("/admin/sales-channels?name=" +
        encodeURIComponent(marker.name), adminHeaders)
      expect(named.count).toEqual(1)
      expect(named.sales_channels).toEqual([expect.objectContaining({
        id: marker.id, name: marker.name, description: marker.description, is_disabled: false,
        deleted_at: null
      })])

      const {data: probed} = await api.get("/admin/sales-channels?q=" +
        encodeURIComponent("settings pagination"), adminHeaders)
      expect(probed.count).toEqual(1)
      expect(probed.sales_channels.map(row => row.id)).toEqual([marker.id])

      const seen = []
      for (let offset = 0; offset < widened.count; offset += 2) {
        const {data: page} = await api.get(`/admin/sales-channels?limit=2&offset=${offset}`,
          adminHeaders)
        expect(page.count).toEqual(widened.count)
        expect(page.limit).toEqual(2)
        expect(page.offset).toEqual(offset)
        expect(page.sales_channels.length).toBeLessThanOrEqual(2)
        seen.push(...page.sales_channels.map(row => row.id))
      }
      expect(seen.length).toEqual(widened.count)
      expect(new Set(seen).size).toEqual(widened.count)
      expect(seen).toContain(marker.id)
    })

    it("attaches and detaches a stock location from a sales channel", async () => {
      const {data} = await api.post("/admin/stock-locations", {name: "Settings detach depot"},
        adminHeaders)
      const location = data.stock_location
      assert.ok(location?.id, "stock-location setup returned no ID")
      const pair = [salesChannel1.id, salesChannel2.id].sort()

      await api.post(`/admin/stock-locations/${location.id}/sales-channels`,
        {add: [salesChannel1.id, salesChannel2.id]}, adminHeaders)
      expect((await channelsAt(`/admin/stock-locations/${location.id}?fields=*sales_channels`)).sort())
        .toEqual(pair)
      expect((await listing(`/admin/sales-channels?location_id=${location.id}`)).sort()).toEqual(pair)

      const {data: released} = await api.post(`/admin/stock-locations/${location.id}/sales-channels`,
        {remove: [salesChannel2.id]}, adminHeaders)
      expect(released.stock_location.id).toEqual(location.id)
      expect(await channelsAt(`/admin/stock-locations/${location.id}?fields=*sales_channels`))
        .toEqual([salesChannel1.id])
      expect(await listing(`/admin/sales-channels?location_id=${location.id}`))
        .toEqual([salesChannel1.id])
    })

    it("keeps product membership and the description through a channel rename", async () => {
      await api.post(`/admin/sales-channels/${salesChannel1.id}/products`, {add: [product.id]},
        adminHeaders)
      expect(await productChannels(product.id)).toEqual([salesChannel1.id])

      const {data: renamed} = await api.post(`/admin/sales-channels/${salesChannel1.id}`,
        {name: "Settings renamed"}, adminHeaders)
      expect(renamed.sales_channel).toEqual(expect.objectContaining({
        id: salesChannel1.id, name: "Settings renamed", description: salesChannel1.description,
        is_disabled: false
      }))
      expect(await productChannels(product.id)).toEqual([salesChannel1.id])

      await api.post(`/admin/sales-channels/${salesChannel1.id}/products`, {remove: [product.id]},
        adminHeaders)
      expect(await productChannels(product.id)).toEqual([])
    })
  })
})
