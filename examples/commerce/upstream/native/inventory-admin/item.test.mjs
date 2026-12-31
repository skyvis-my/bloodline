import {describe, before, beforeEach} from "node:test"
import {cases} from "./item-cases.mjs"
import {listAll} from "./paged.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// Native runner for the item slice: the Admin inventory-item lane of
// inventory/admin/inventory.spec.ts, Market only. Every body is byte-exact upstream text, so all
// adaptation lives here. The bodies seed themselves (each files the shelves and holds it asserts
// on), so the runner only hands them one inventory item, two stock locations and a shipping
// profile, then resets the shared rows the way parity/inventory/run.test.mjs replays dbUtils.snapshot().
const [{api, adminHeaders}] = directories()

describe("native Admin inventory items", () => {
  const inventoryItem1 = {}, stockLocation1 = {}, stockLocation2 = {}, shippingProfile = {}
  // The item document lists location levels ordered by the location handle, while the retrieve
  // bodies expect loc1 before loc2 as a plain array, so the fixtures carry handles that sort
  // in the asserted order (native/admin/catalog/inventory.sql:54).
  const shelves = [[stockLocation1, "item-a", "loc1"], [stockLocation2, "item-b", "loc2"]]
  // Items the bodies register themselves, matched on the handle they were filed with. A body that
  // creates sku "test-sku" twice (the create lane) collides with the first one unless it is gone.
  const filed = ["test-sku", "test-sku-lb", "test item", "test desc", "test sku"]

  const shelf = (row) => row.location_id ?? row.location
  const createItem = async () => Object.assign(inventoryItem1, (await api.post("/admin/inventory-items",
    {sku: "12345", origin_country: "UK", hs_code: "hs001", mid_code: "mids",
      material: "material", weight: 300, length: 100, height: 200, width: 150}, adminHeaders)).data.inventory_item)
  const listed = async (item) => (await api.get(`/admin/inventory-items/${item}/location-levels`, adminHeaders)
    .then((response) => response.data, () => ({}))).inventory_levels ?? []
  const drop = async (item) => {
    const rows = await listed(item)
    if (!rows.length) return
    for (const row of rows) {
      if (row.incoming_quantity) await api.post(`/admin/inventory-items/${item}/location-levels/${shelf(row)}`,
        {incoming_quantity: 0}, adminHeaders)
    }
    await api.post(`/admin/inventory-items/${item}/location-levels/batch`,
      {delete: rows.map((row) => row.id), force: true}, adminHeaders).catch(() => {})
    for (const row of await listed(item))
      await api.delete(`/admin/inventory-items/${item}/location-levels/${shelf(row)}`, adminHeaders).catch(() => {})
  }
  const clear = async () => {
    const held = await listAll(api, adminHeaders, "/admin/reservations", "reservations").catch(() => [])
    for (const row of held) await api.delete("/admin/reservations/" + row.id, adminHeaders).catch(() => {})
    await drop(inventoryItem1.id)
    for (const row of await listAll(api, adminHeaders, "/admin/inventory-items", "inventory_items")) {
      const named = (row.sku ?? row.title ?? row.description ?? "").toLowerCase()
      if (row.id === inventoryItem1.id || !filed.includes(named)) continue
      // A filed item with a shelf refuses the delete, so the level goes first and the item after.
      if (await api.delete("/admin/inventory-items/" + row.id, adminHeaders).then(() => false, () => true)) {
        await drop(row.id)
        await api.delete("/admin/inventory-items/" + row.id, adminHeaders).catch(() => {})
      }
    }
  }

  before(async () => {
    for (const [holder, handle, name] of shelves)
      Object.assign(holder, (await api.post("/admin/stock-locations", {id: handle, name, country: "us"}, adminHeaders)).data.stock_location)
    // The variant lane of the delete case posts a product against this profile, and a demo store
    // that already owns the label answers 409, so an existing profile is as good as a new one.
    Object.assign(shippingProfile, (await api.post("/admin/shipping-profiles",
      {name: "Item slice", type: "default"}, adminHeaders).then((response) => response.data.shipping_profile,
      async () => (await api.get("/admin/shipping-profiles", adminHeaders)).data.shipping_profiles?.[0]) ?? {}))
    await createItem()
  })

  beforeEach(async () => {
    await clear()
    // The deletion cases retire the shared item, so the next body gets it back before it runs.
    if (!await api.get(`/admin/inventory-items/${inventoryItem1.id}`, adminHeaders)
      .then((response) => response.data.inventory_item, () => null)) await createItem()
  })

  cases({api, adminHeaders, inventoryItem1, stockLocation1, stockLocation2, shippingProfile})
})
