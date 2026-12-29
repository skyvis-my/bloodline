// Executed by the pinned Medusa CLI against a copy of the public schema only.
const assert = require("node:assert/strict")
const { Modules, ContainerRegistrationKeys } = require("@medusajs/framework/utils")

exports.default = async function readModels({ container }) {
  const product = await container.resolve(Modules.PRODUCT).retrieveProduct("tea", { relations: ["variants"] })
  assert.deepEqual(product.variants.map(v => v.id), ["variant_tea"])
  const prices = await container.resolve(Modules.PRICING).retrievePriceSet("pset_tea", { relations: ["prices"] })
  assert.equal(Number(prices.prices[0].amount), 12)
  const levels = await container.resolve(Modules.INVENTORY).listInventoryLevels({ location_id: "loc_demo" })
  assert.equal(Number(levels.find(l => l.inventory_item_id === "iitem_tea").stocked_quantity), 101)

  const carts = await container.resolve(Modules.CART).listCarts({}, { relations: ["items"] })
  assert.equal(carts.filter(c => c.completed_at).length, 3)
  const orders = await container.resolve(Modules.ORDER).listOrders({}, { relations: ["items", "summary"] })
  assert.deepEqual(orders.map(o => o.status).sort(), ["canceled", "completed", "pending"])
  const delivered = orders.find(o => o.status === "completed")
  assert.equal(delivered.items[0].product_id, "tea")
  assert.equal(Number(delivered.items[0].quantity), 2)

  const payments = await container.resolve(Modules.PAYMENT).listPayments({}, { relations: ["captures", "refunds"] })
  assert.equal(payments.length, 1)
  assert.deepEqual(payments[0].captures.map(c => Number(c.amount)), [25.68])
  assert.deepEqual(payments[0].refunds.map(r => Number(r.amount)), [5.68])
  const shipments = await container.resolve(Modules.FULFILLMENT).listFulfillments({}, { relations: ["items"] })
  assert.equal(shipments.length, 1)
  assert.ok(shipments[0].delivered_at)
  assert.equal(shipments[0].items[0].line_item_id, delivered.items[0].id)

  const query = container.resolve(ContainerRegistrationKeys.QUERY)
  const { data } = await query.graph({
    entity: "order", fields: ["id", "total", "cart.id", "payment_collections.id"], filters: { id: delivered.id }
  })
  assert.equal(Number(data[0].total), 25.68)
  assert.equal(data[0].cart.id, delivered.id)
  assert.equal(data[0].payment_collections[0].id, payments[0].payment_collection_id)
  console.log("Verified Medusa service reads and cross-module links")
}
