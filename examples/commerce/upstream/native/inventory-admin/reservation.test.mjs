import {describe, before, beforeEach} from "node:test"
import {bind, cases} from "./reservation-cases.mjs"
import {listAll} from "./paged.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const [{api, adminHeaders}] = directories()

const stockLocation1 = {}
const inventoryItem1 = {}
const pinned = {line: "line-item-id-1"}
// The soft-delete/restore rows re-file the hold they deleted, so the runner keeps
// the quantity and handle the pinned beforeAll used for that group.
let cycle

const post = async (path, body) => (await api.post("/admin/" + path, body, adminHeaders)).data
const restock = (stocked_quantity) =>
  post(`inventory-items/${inventoryItem1.id}/location-levels/${stockLocation1.id}`, {stocked_quantity})
const hold = (quantity, id) => post("reservations", {
  ...(id ? {id} : {}),
  line_item_id: pinned.line,
  inventory_item_id: inventoryItem1.id,
  location_id: stockLocation1.id,
  quantity,
})

// The upstream getLevel reads the level through the location-levels list, which the
// market answers with both Medusa field names and its own, so no projection is needed.
async function getLevel() {
  const {data} = await api.get(`/admin/inventory-items/${inventoryItem1.id}/location-levels`, adminHeaders)
  return data.inventory_levels[0]
}

// softDeleteReservationItems and restoreReservationItems are direct service calls, not
// HTTP routes, so the runner walks the closest documented market behavior: DELETE restores
// the reserved quantity and soft-deletes, and POST under the same handle re-files that row.
const inventoryService = {
  softDeleteReservationItems: async ([id]) => {
    await api.delete("/admin/reservations/" + id, adminHeaders)
  },
  restoreReservationItems: async ([id]) => {
    await hold(cycle.quantity, id)
  },
}

// Row order follows reservation.ranges.json: create, create shortage, update shortage,
// description, quantity, delete, then the two soft-delete/restore cycles.
async function seed(row) {
  if (row < 2) {
    cycle = undefined
    return undefined
  }
  if (row < 6) {
    cycle = undefined
    const held = await post("reservations", {
      line_item_id: pinned.line,
      inventory_item_id: inventoryItem1.id,
      location_id: stockLocation1.id,
      description: "test description",
      quantity: 1,
    })
    return held.reservation.id
  }
  await restock(10)
  const held = await hold(5, "reservation-cycle")
  cycle = {id: held.reservation.id, quantity: 5}
  return cycle.id
}

describe("market Admin reservations core CRUD", () => {
  before(async () => {
    Object.assign(stockLocation1, (await post("stock-locations", {name: "loc1"})).stock_location)
    Object.assign(inventoryItem1, (await post("inventory-items", {sku: "hold12345"})).inventory_item)
    await post(`inventory-items/${inventoryItem1.id}/location-levels`,
      {location_id: stockLocation1.id, stocked_quantity: 100})
  })
  beforeEach(async () => {
    for (const held of await listAll(api, adminHeaders, "/admin/reservations", "reservations")) {
      await api.delete("/admin/reservations/" + held.id, adminHeaders)
    }
    cycle = undefined
    await restock(100)
  })
  bind(seed)
  cases({api, adminHeaders, inventoryItem1, stockLocation1, getLevel, inventoryService})
})
