// Native runner for the pinned fulfillment module-service option bodies (shipping-option-cases.mjs).
//
// The upstream spec calls the fulfillment module service directly. This runner answers the same
// calls through the Admin routes the native Blood server serves, so the pinned bodies stay verbatim:
//
//   POST   /admin/fulfillment-sets                       service.createFulfillmentSets
//   POST   /admin/fulfillment-sets/{id}/service-zones    service.createServiceZones (+ its country filing)
//   POST   /admin/shipping-profiles                      service.createShippingProfiles
//   POST   /admin/shipping-options                       service.createShippingOptions (one call per row)
//   GET    /admin/shipping-options?limit=100             service.listShippingOptions / listShippingOptionRules
//   GET    /admin/shipping-options/{id}                  service.retrieveShippingOption
//   POST   /admin/shipping-options/{id}                  service.upsertShippingOptions (one call per row)
//   GET    /admin/shipping-option-types?limit=100        service.listShippingOptionTypes
//   DELETE /admin/shipping-{options,option-types,profiles,sets}/...  per-body sweep
//
// Run it with FIXTURE and MARKET_BASE pointed at the native server; without them the suite skips.
import {after, afterEach, before, describe} from "node:test"
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./shipping-option-cases.mjs"

const options = "/admin/shipping-options"
const types = "/admin/shipping-option-types"
const profiles = "/admin/shipping-profiles"
const sets = "/admin/fulfillment-sets"
// The seeded US region is the only price lane the native option route resolves without a caller-supplied
// price set, and the trials post exactly this (admin/shipping/options.blood:70).
const region = "reg_us"
// Native fulfillment sets ship only the "shipping" and "return" kinds, so the pinned label's kind is
// filed as shipping; the pinned bodies read the id only.
const setKind = "shipping"
// The only fulfillment provider the native server registers and offers (admin/shipping/layouts.blood:57).
const providerId = "manual_manual"

// A row the previous sweep already retired is a clean sweep, not a failure.
const settled = (headers) => ({...headers, validateStatus: (status) => status === 200 || status === 404})

// The same defaults as generateCreateShippingOptionsData in ../../__fixtures__/shipping-options.ts at the
// pinned commit: a random name and type triple, flat pricing, an opaque data bag and one weight rule.
function generateCreateShippingOptionsData({name, service_zone_id, shipping_profile_id, provider_id,
  price_type, rules, type, data}) {
  const randomString = Math.random().toString(36).substring(7)
  return {
    service_zone_id,
    shipping_profile_id,
    provider_id,
    type: type ?? {
      code: "test-type_" + randomString,
      description: "test-description_" + randomString,
      label: "test-label_" + randomString,
    },
    data: data ?? {amount: 1000},
    name: name ?? Math.random().toString(36).substring(7),
    price_type: price_type ?? "flat",
    rules: rules ?? [{attribute: "weight", operator: "eq", value: "test"}],
  }
}

const skip = process.env.FIXTURE && process.env.MARKET_BASE
  ? false
  : "requires the native Blood server: set FIXTURE and MARKET_BASE, then run sh examples/commerce/run.sh native contracts"

describe("native Admin shipping options and option types", {skip}, () => {
  const market = directories().find(entry => entry.name === "market")
  assert.ok(market, "The market directory is missing from the fixture")
  const {api, adminHeaders} = market

  const seenZones = new Map() // set id -> zone ids already filed there
  const filed = [] // zones created by the running body, dropped by afterEach
  let filings = 0 // sets filed by this run, used to keep their names apart

  function pick(data, key, where) {
    assert.ok(data && data[key] !== undefined, `${key} is missing from ${where}`)
    return data[key]
  }
  function lane(data, key, where) {
    const value = pick(data, key, where)
    assert.ok(Array.isArray(value), `${key} is not a list in ${where}`)
    return value
  }

  // The native option document carries the type triple expanded and no shipping_option_type_id member;
  // the module DTO name is answered from the expanded row's own id (19_options.sql:110).
  function optionDocument(doc, where) {
    const option = pick(doc, "shipping_option", where)
    assert.ok(option?.id, `the option document has no id in ${where}`)
    return {...option, shipping_option_type_id: option.type?.id ?? null}
  }

  function ruleBody(rule) {
    return {attribute: rule.attribute, operator: rule.operator, value: rule.value}
  }

  // One Admin page is 100 rows and the registry routes report the tenant-wide count next to it, so a
  // registry larger than one page fails loudly instead of under-counting for a pinned body.
  async function page(route, key) {
    const {data} = await api.get(`${route}?limit=100`, adminHeaders)
    const rows = lane(data, key, route)
    const count = pick(data, "count", route)
    assert.ok(count <= 100, `${route} reports ${count} rows, more than one page can read`)
    return rows
  }
  const liveOptions = () => page(options, "shipping_options")
  const liveTypes = () => page(types, "shipping_option_types")

  async function makeZone(setId, name) {
    const known = seenZones.get(setId) ?? new Set()
    const body = {name: `${name}-${setId}`, geo_zones: [{type: "country", country_code: "us"}]}
    const {data} = await api.post(`${sets}/${setId}/service-zones`, body, adminHeaders)
    const filedSet = pick(data, "fulfillment_set", `POST ${sets}/${setId}/service-zones`)
    const rows = lane(filedSet, "service_zones", `POST ${sets}/${setId}/service-zones`)
    const fresh = rows.filter(row => !known.has(row.id))
    assert.equal(fresh.length, 1, `one new service zone was expected on ${setId}, got ${fresh.length}`)
    for (const row of rows) known.add(row.id)
    seenZones.set(setId, known)
    filed.push({setId, zoneId: fresh[0].id})
    return fresh[0]
  }

  // The pinned bodies count rows in the tenant's option, type and profile registries (one rule, one
  // type, two options), so each registry has to start empty. Nothing in the demo seed writes an option,
  // option type or profile row, which leaves only leftovers from an aborted run (and any other suite
  // posting to this tenant at the same time) to clear. Removal is soft everywhere, so sweeping never
  // strands a seeded order or fulfilment.
  async function sweep() {
    for (const row of await liveOptions()) {
      await api.delete(`${options}/${row.id}`, settled(adminHeaders))
    }
    for (const row of await liveTypes()) {
      await api.delete(`${types}/${row.id}`, settled(adminHeaders))
    }
    for (const row of await page(profiles, "shipping_profiles")) {
      await api.delete(`${profiles}/${row.id}`, settled(adminHeaders))
    }
    while (filed.length) {
      const {setId, zoneId} = filed.pop()
      await api.delete(`${sets}/${setId}/service-zones/${zoneId}`, settled(adminHeaders))
      seenZones.get(setId)?.delete(zoneId)
    }
  }

  before(async () => { await sweep() })
  afterEach(async () => { await sweep() })
  after(async () => { await sweep() })

  const service = {
    async createFulfillmentSets({name, service_zones: requested}) {
      // The route keys a set by its generated id and the sibling zone suite reports one name per
      // site, so the pinned label is filed under a run-local counter and the kind is the shipping
      // one. Both pinned bodies read the id only.
      const {data} = await api.post(sets, {name: `${name}-${++filings}`, type: setKind}, adminHeaders)
      const created = pick(data, "fulfillment_set", `POST ${sets}`)
      assert.ok(created.id, "the fulfillment set was filed without an id")
      const zones = []
      for (const zone of requested ?? []) zones.push(await makeZone(created.id, zone.name))
      return {...created, service_zones: zones}
    },
    async createServiceZones({name, fulfillment_set_id: setId}) {
      return makeZone(setId, name)
    },
    async createShippingProfiles({name, type}) {
      const {data} = await api.post(profiles, {name, type}, adminHeaders)
      return pick(data, "shipping_profile", `POST ${profiles}`)
    },
    async createShippingOptions(input) {
      const batch = Array.isArray(input)
      const made = []
      for (const item of batch ? input : [input]) {
        // Native creation requires a price lane, a zone, a profile and a type, and takes the type
        // object or its id but never both (19_options.sql:431-435). The pinned rows carry no prices,
        // so the lane is priced from the data amount the row itself declares.
        const body = {
          name: item.name,
          service_zone_id: item.service_zone_id,
          shipping_profile_id: item.shipping_profile_id,
          provider_id: item.provider_id,
          price_type: item.price_type,
          type: {label: item.type.label, code: item.type.code, description: item.type.description},
          data: item.data,
          rules: (item.rules ?? []).map(ruleBody),
          prices: [{region_id: region, amount: item.data?.amount ?? 1000}],
        }
        const {data} = await api.post(options, body, adminHeaders)
        made.push(optionDocument(data, `POST ${options}`))
      }
      return batch ? made : made[0]
    },
    async listShippingOptions(filter = {}) {
      // The option list accepts id, zone, profile, provider, type, location, is_return and q only
      // (19_options.sql:146-148); a name filter is applied to the rows the server just returned.
      const listed = await liveOptions()
      return listed.filter(row => filter.name === undefined || row.name === filter.name)
    },
    async retrieveShippingOption(id) {
      const {data} = await api.get(`${options}/${id}`, adminHeaders)
      return optionDocument(data, `GET ${options}/${id}`)
    },
    async upsertShippingOptions(rows) {
      const batch = Array.isArray(rows)
      const saved = []
      for (const item of batch ? rows : [rows]) {
        const {id, service_zone_id: _zone, ...rest} = item
        assert.ok(id, "an upserted option row is missing its id")
        // A stored option keeps its lane: the native update route refuses a service_zone_id member
        // outright (19_options.sql:430-431), and the pinned rows re-send the zone they already hold.
        const body = {...rest, ...(rest.rules ? {rules: rest.rules.map(ruleBody)} : {})}
        const {data} = await api.post(`${options}/${id}`, body, adminHeaders)
        saved.push(optionDocument(data, `POST ${options}/${id}`))
      }
      return batch ? saved : saved[0]
    },
    async listShippingOptionRules() {
      // No route lists option rules on their own; every live row is read off its option document,
      // which already carries the inline rules the pinned bodies filed.
      return (await liveOptions()).flatMap(row => row.rules ?? [])
    },
    async listShippingOptionTypes() {
      return liveTypes()
    },
  }

  cases({service, providerId, generateCreateShippingOptionsData})
})
