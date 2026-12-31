// Market-only contract suite for the stock location <-> sales channel link slice. The pinned body is
// a byte-exact copy of the Medusa v2.25.6 link-modules spec (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9),
// recorded in location-link.ranges.json and verified against the git objects by source-check.mjs here.
//
// Upstream drives the link through the module container (scService, locationService, remoteLink,
// remoteQuery); here directories() picks the native Blood entry (name "market") and every one of those
// four seams is served over the Admin link routes instead. The pinned region is untouched: the runner
// creates, links, reads back and retires over HTTP, and the assertions still measure the native rows.
import {after, describe} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./location-link-cases.mjs"

const locations = "/admin/stock-locations"
const channels = "/admin/sales-channels"
// A link the previous sweep already retired is a clean teardown, not a failure.
const settled = (config) => ({...config, validateStatus: (status) => status === 200 || status === 404})

const live = Boolean(process.env.FIXTURE && process.env.MARKET_BASE)
describe("native Admin stock location <-> sales channel links", {
  skip: live ? false
    : "requires the running native server: set FIXTURE and MARKET_BASE, then run sh examples/commerce/run.sh native contracts shipping",
}, async () => {
  const [{name, api, adminHeaders}] = directories()
  assert.equal(name, "market", "Native slices pin the market entry only")

  const Modules = {SALES_CHANNEL: "sales_channel", STOCK_LOCATION: "stock_location"}
  const createdChannels = []
  const createdLocations = []
  // The native link read expands sales_channels ORDER BY c.id (admin/catalog/locations.sql:22-33) while the
  // pinned assertion lists the EU location's channels in declaration order, so channel ids have to sort the
  // way they were created: a constant-width serial does that. The fixed-width nonce keeps a rerun after an
  // aborted sweep off a still-live channel id, which the native create answers with 409.
  const nonce = Date.now().toString(36).slice(-6)
  let serial = 0

  async function createSalesChannels({name: label}) {
    const id = `ll${nonce}${String(++serial).padStart(2, "0")}`
    // An explicit channel id also requires kind and currency on this route (admin/catalog/channels.sql:136-141).
    const {data} = await api.post(channels, {id, name: label, kind: "online", currency: "usd"}, adminHeaders)
    const saved = data.sales_channel ?? data.channel
    assert.equal(saved?.id, id, `Native did not create sales channel ${id}`)
    createdChannels.push(id)
    return saved
  }

  async function createStockLocations({name: label}) {
    const {data} = await api.post(locations, {name: label}, adminHeaders)
    const saved = data.stock_location
    assert.ok(saved?.id, `Native did not create a stock location for ${label}`)
    createdLocations.push(saved.id)
    return saved
  }

  // Native retrieve exposes two disjoint projections: ?fields=*sales_channels answers {id, sales_channels}
  // and the plain retrieve answers {id, name, ...} with no channels (admin/catalog/locations.sql:84-97), so
  // the pinned query's id + name + sales_channels shape is read as that documented pair of Admin GETs.
  async function readLocation(id) {
    const {data: expanded} = await api.get(`${locations}/${id}?fields=*sales_channels`, adminHeaders)
    const {data: base} = await api.get(`${locations}/${id}`, adminHeaders)
    assert.ok(Array.isArray(expanded.stock_location?.sales_channels),
      `Native did not expand the channel links of ${id}`)
    return {...base.stock_location, sales_channels: expanded.stock_location.sales_channels}
  }

  // remoteLink.create takes one descriptor per pair; the Admin link route takes one add array per location
  // (admin/catalog/locations.sql:358-389), so pairs are grouped by location and posted as that delta.
  async function linkCreate(links) {
    const rows = Array.isArray(links) ? links : [links]
    const byLocation = new Map()
    for (const row of rows) {
      let salesChannelId
      let stockLocationId
      for (const [module, keys] of Object.entries(row)) {
        if (module === Modules.SALES_CHANNEL) {
          assert.deepEqual(Object.keys(keys), ["sales_channel_id"], "Unexpected sales channel link key")
          salesChannelId = keys.sales_channel_id
        } else if (module === Modules.STOCK_LOCATION) {
          assert.deepEqual(Object.keys(keys), ["stock_location_id"], "Unexpected stock location link key")
          stockLocationId = keys.stock_location_id
        } else {
          assert.fail(`Native location-link adapter does not serve the ${module} side`)
        }
      }
      assert.ok(salesChannelId && stockLocationId, "Link row must pair a channel with a location")
      const members = byLocation.get(stockLocationId) ?? []
      members.push(salesChannelId)
      byLocation.set(stockLocationId, members)
    }
    for (const [stockLocationId, add] of byLocation) {
      await api.post(`${locations}/${stockLocationId}/sales-channels`, {add}, adminHeaders)
    }
  }

  after(async () => {
    // Retiring a location drops its channel links (admin/catalog/locations.sql:295-296), and the tenant
    // default loc_<tenant> is protected from delete, so only this run's own rows are ever touched.
    for (const id of createdLocations) {
      await api.delete(`${locations}/${id}`, settled(adminHeaders))
    }
    for (const id of createdChannels) {
      await api.delete(`${channels}/${id}`, settled(adminHeaders))
    }
  })

  cases({
    Modules,
    scService: {createSalesChannels},
    locationService: {createStockLocations},
    remoteLink: {create: linkCreate},
    remoteQueryObjectFromString: ({entryPoint, fields, variables}) => ({entryPoint, fields, variables}),
    async remoteQuery(query) {
      assert.equal(query.entryPoint, "stock_locations", `Native adapter does not serve ${query.entryPoint}`)
      // Every location in the tenant would need a scan, and the native list route cannot expand
      // sales_channel links, so an unscoped query is refused instead of narrowed to suit the assertion.
      assert.ok(query.variables?.id, "Native location link reads must be scoped to one location id")
      return [await readLocation(query.variables.id)]
    },
  })
})
