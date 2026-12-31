// Shared Market seeding for the native Admin orders suites.
//
// The upstream order specs get a checked-out order from createOrderSeeder, which needs a module
// container to mint a publishable key, link a variant to its inventory item and build a manual
// shipping option. Market has none of that, so the suites in this folder seed the same order over
// HTTP, following parity/order-cancel-completed/run.test.mjs and native/checkout-client.mjs:
// region, channel, published variant, cart, quote, payment collection, session, completion, then
// shipment and delivery, because Market refuses to complete an order whose lines are undelivered.
import {randomUUID} from "node:crypto"
import assert from "node:assert/strict"

let serial = 0

export async function checkoutOrder({api, adminHeaders, storeHeaders,
  quantity = 1, price = 100, manageInventory = false, deliver = true,
  email = "tony@stark-industries.com"} = {}) {
  const tag = ++serial
  const admin = async (path, body) => (await api.post("/admin/" + path, body, adminHeaders)).data
  const see = async (path) => (await api.get(path, adminHeaders)).data

  const {region} = await admin("regions", {name: "Orders " + tag, currency_code: "usd",
    payment_providers: ["pp_system_default"]})
  assert.ok(region?.id, "the seeded region needs an id")

  const {sales_channel: salesChannel} = await admin("sales-channels",
    {name: "Orders channel " + tag, id: "orders-" + tag, kind: "retail", currency: "usd"})
  assert.ok(salesChannel?.id, "the seeded channel needs an id")

  const {product} = await admin("products", {
    title: "Orders fixture " + tag,
    status: "published",
    sales_channels: [{id: salesChannel.id}],
    options: [{title: "size", values: ["large"]}],
    variants: [{title: "large", sku: "orders-" + tag, options: {size: "large"},
      manage_inventory: manageInventory, prices: [{currency_code: "usd", amount: price}]}],
  })
  const variant = product?.variants?.[0]
  assert.ok(variant?.id, "the seeded variant needs an id")

  const order = await checkout({api, adminHeaders, storeHeaders, region, salesChannel, variant,
    quantity, email, deliver})
  return {region, salesChannel, product, variant, cart: order.cart, order, admin, see, tag}
}

// checkout runs the quote, payment and completion ordering Market requires and returns the
// order read back through Admin, so a suite can seed as many orders as its bodies need.
export async function checkout({api, adminHeaders, storeHeaders, region, salesChannel, variant,
  quantity = 1, email = "tony@stark-industries.com", items, shipping = true, deliver = true}) {
  const admin = async (path, body) => (await api.post("/admin/" + path, body, adminHeaders)).data
  const cartItems = items ?? [{quantity, variant_id: variant.id}]

  const {cart} = (await api.post("/store/carts", {region_id: region.id,
    sales_channel_id: salesChannel.id, email, items: cartItems}, storeHeaders)).data
  assert.ok(cart?.id, "the seeded cart needs an id")

  let version = cart.version
  if (shipping) {
    // Market freezes the total that completion is checked against, so the quote has to come first.
    const {cart: quoted} = (await api.post("/store/carts/" + cart.id + "/quote",
      {email, address: "1 Main St", country: "us", coupon: ""}, storeHeaders)).data
    assert.ok(quoted?.quote, "the cart must carry a quote before payment")
    version = quoted.version
  }

  const {payment_collection: collection} = (await api.post("/store/payment-collections",
    {cart_id: cart.id}, storeHeaders)).data
  assert.ok(collection?.id, "the cart needs a payment collection")
  await api.post("/store/payment-collections/" + collection.id + "/payment-sessions",
    {provider_id: "pp_system_default"}, storeHeaders)

  const headers = {...storeHeaders.headers}
  if (version !== undefined) headers["If-Match"] = '"' + version + '"'
  headers["Idempotency-Key"] = randomUUID()
  headers.Prefer = "return=representation"
  const {order: placed} = (await api.post("/store/carts/" + cart.id + "/complete",
    {}, {headers})).data
  const order_id = placed?.id ?? cart.order_id
  assert.ok(order_id, "checkout must report the order it created")

  // Every line has to be delivered before Market accepts a completion on an RMA-able order.
  if (deliver) for (const status of ["shipped", "delivered"])
    await admin("orders/" + order_id + "/fulfillment", {status})

  const {order} = await api.get("/admin/orders/" + order_id, adminHeaders).then((r) => r.data)
  return {...order, cart}
}
