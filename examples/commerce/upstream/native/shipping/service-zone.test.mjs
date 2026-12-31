// Native runner for the pinned fulfillment module-service zone bodies (service-zone-cases.mjs).
//
// The upstream specs call the fulfillment module service directly. This runner answers the same
// calls through the Admin routes the native Blood server serves, so the pinned bodies stay verbatim:
//
//   POST   /admin/stock-locations                         fulfillment set parent (fresh per run)
//   POST   /admin/stock-locations/{site}/fulfillment-sets service.createFulfillmentSets
//   POST   /admin/fulfillment-sets/{id}/service-zones     service.createServiceZones
//   POST   /admin/fulfillment-sets/{id}/service-zones/{z} service.createGeoZones (full coverage filing)
//   GET    /admin/fulfillment-sets/{id}/service-zones/{z} live zone row, with its geo zones
//   DELETE /admin/fulfillment-sets/{id}/service-zones/{z} per-body cleanup
//   DELETE /admin/stock-locations/{site}                  cascade cleanup for sets, zones, coverage
//
// Run it with FIXTURE and MARKET_BASE pointed at the native server; without them the suite skips.
import {after, afterEach, before, describe} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./service-zone-cases.mjs"

// The same labels as GeoZoneType in @medusajs/framework/utils at the pinned commit; the native
// geo_zones rows accept exactly these four in the "type" member.
const GeoZoneType = {COUNTRY: "country", PROVINCE: "province", CITY: "city", ZIP: "zip"}
const site = `native-service-zone-${process.pid}`
const admin = () => {
  const market = directories().find(entry => entry.name === "market")
  assert.ok(market, "The market directory is missing from the fixture")
  return market
}
const skip = process.env.FIXTURE && process.env.MARKET_BASE
  ? false
  : "requires the native Blood server: set FIXTURE and MARKET_BASE, then run sh examples/commerce/run.sh native contracts"

describe("native service zones and geo zones", {skip}, () => {
  const {api, adminHeaders} = admin()
  const seenSets = new Set()
  const zones = new Map() // live zone id -> owning fulfillment set id
  const seenZones = new Map() // fulfillment set id -> zone ids already filed there
  let filed = [] // zones created by the running body, dropped by afterEach
  let filings = 0

  const rows = (value, key) => {
    assert.ok(value && Array.isArray(value[key]), `${key} is missing from ${JSON.stringify(value)}`)
    return value[key]
  }

  // A geo zone is only stored through its parent filing, so a new row is sent as the zone's whole
  // coverage: every stored row named by id, unchanged, plus the new one.
  function coverage(geoZones, extra) {
    const listed = geoZones.map(row => {
      const item = {id: row.id, type: row.type, country_code: row.country_code}
      if (row.type !== GeoZoneType.COUNTRY && row.province_code) item.province_code = row.province_code
      if ((row.type === GeoZoneType.CITY || row.type === GeoZoneType.ZIP) && row.city) item.city = row.city
      if (row.type === GeoZoneType.ZIP && row.postal_expression) item.postal_expression = row.postal_expression
      return item
    })
    if (extra) listed.push(extra)
    return listed
  }

  function filing(geoZones) {
    return (geoZones ?? []).map(row => {
      const item = {type: row.type, country_code: row.country_code}
      if (row.type !== GeoZoneType.COUNTRY) item.province_code = row.province_code
      if (row.type === GeoZoneType.CITY || row.type === GeoZoneType.ZIP) item.city = row.city
      if (row.type === GeoZoneType.ZIP) item.postal_expression = row.postal_expression
      return item
    })
  }

  async function read(setId, zoneId) {
    const {data} = await api.get(
      `/admin/fulfillment-sets/${setId}/service-zones/${zoneId}`, adminHeaders)
    assert.ok(data.service_zone, `zone ${zoneId} was not read back`)
    return data.service_zone
  }

  async function live() {
    const listed = []
    for (const [zoneId, setId] of zones) listed.push(await read(setId, zoneId))
    return listed
  }

  before(async () => {
    const {data} = await api.post(
      `/admin/stock-locations`, {id: site, name: "Service Zone Site", country: "us"}, adminHeaders)
    assert.equal(data.location?.id, site, "The service zone site was not filed")
  })

  afterEach(async () => {
    while (filed.length) {
      const {setId, zoneId} = filed.pop()
      await api.delete(
        `/admin/fulfillment-sets/${setId}/service-zones/${zoneId}`,
        {...adminHeaders, validateStatus: status => status === 200 || status === 404})
      zones.delete(zoneId)
      seenZones.get(setId)?.delete(zoneId)
    }
  })

  after(async () => {
    await api.delete(`/admin/stock-locations/${site}`,
      {...adminHeaders, validateStatus: status => status === 200 || status === 404})
  })

  const service = {
    async createFulfillmentSets({name}) {
      // The native route keeps one name per site and only ships the "shipping" and "return" kinds,
      // so the label is filed under a run-local counter and the kind is the shipping one. The pinned
      // bodies read the id only.
      const {data} = await api.post(`/admin/stock-locations/${site}/fulfillment-sets?fields=id,*fulfillment_sets`,
        {name: `${name}-${++filings}`, type: "shipping"}, adminHeaders)
      const filedSets = rows(data.stock_location, "fulfillment_sets")
      const created = filedSets.filter(row => !seenSets.has(row.id))
      assert.equal(created.length, 1, `one new fulfillment set was expected, got ${created.length}`)
      for (const row of filedSets) seenSets.add(row.id)
      seenZones.set(created[0].id, new Set())
      return created[0]
    },
    async createServiceZones({name, fulfillment_set_id: setId, geo_zones: geoZones}) {
      const body = {name}
      if (geoZones) body.geo_zones = filing(geoZones)
      const {data} = await api.post(
        `/admin/fulfillment-sets/${setId}/service-zones`, body, adminHeaders)
      const known = seenZones.get(setId)
      assert.ok(known, `the set ${setId} was not filed by this run`)
      const listed = rows(data.fulfillment_set, "service_zones")
      const created = listed.filter(row => !known.has(row.id))
      assert.equal(created.length, 1, `one new service zone was expected, got ${created.length}`)
      for (const row of listed) known.add(row.id)
      zones.set(created[0].id, setId)
      filed.push({setId, zoneId: created[0].id})
      return created[0]
    },
    async listServiceZones(filter) {
      // No native route lists service zones, so every row is read back from the server by id and the
      // filter is applied to that live data.
      const listed = await live()
      return listed.filter(zone => {
        if (filter.name !== undefined && zone.name !== filter.name) return false
        if (filter.geo_zones?.country_code !== undefined
          && !(zone.geo_zones ?? []).some(row => row.country_code === filter.geo_zones.country_code)) return false
        return true
      })
    },
    async createGeoZones({service_zone_id: zoneId, ...geoZone}) {
      const setId = zones.get(zoneId)
      assert.ok(setId, `the zone ${zoneId} was not filed by this run`)
      const stored = (await read(setId, zoneId)).geo_zones
      const known = new Set(stored.map(row => row.id))
      const {data} = await api.post(`/admin/fulfillment-sets/${setId}/service-zones/${zoneId}`,
        {geo_zones: coverage(stored, filing([geoZone])[0])}, adminHeaders)
      const zone = rows(data.fulfillment_set, "service_zones").find(row => row.id === zoneId)
      assert.ok(zone, `zone ${zoneId} was not returned by its set`)
      const created = rows(zone, "geo_zones").filter(row => !known.has(row.id))
      assert.equal(created.length, 1, `one new geo zone was expected, got ${created.length}`)
      return created[0]
    },
    async listGeoZones(filter) {
      // The same stand-in: coverage is read back from every zone this run filed, then filtered.
      const geo = (await live()).flatMap(zone => zone.geo_zones ?? [])
      return geo.filter(row => {
        if (filter.type !== undefined && row.type !== filter.type) return false
        if (filter.country_code !== undefined && row.country_code !== filter.country_code) return false
        return true
      })
    },
  }

  cases({service, GeoZoneType})
})
