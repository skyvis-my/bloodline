// Lane p15_customer, scope store: the address book against a placed order. Market only, like the
// rest of native/ — directories()[0] is the native server at MARKET_BASE.
//
// Locally authored. ../addresses.test.mjs already pins the four reused
// customer/store/update-customer-address and delete-customer-address bodies, which cover address
// CRUD and the cross-customer 404. Neither the reference nor the market side of those bodies says
// anything about an order that was already placed, so this suite pins that separately: the address
// book is a live document and the order is not allowed to follow it.
//
// The protection is structural. shop.checkout mints a fresh order_address row per completion
// (native/sql/30_checkout.sql:116-135, ids from shop.uid('ordaddr_')) and copies the quoted values
// out of cart_address, then points order.shipping_address_id / billing_address_id at those new rows
// (native/sql/30_checkout.sql:159-165). Nothing on the order reads public.customer_address, so an
// address-book write has no path to an order. These assertions fail the moment someone replaces a
// copy with a foreign key, which is exactly the refactor that would otherwise be invisible.
//
// Run: sh run.sh native contracts customer-store
import {after, before, describe, it} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {address, native, seedCatalog, seedOrder} from "../account/fixture.mjs"

const {api, admin, adminHeaders} = native()
const owner = "alice"
const session = who => ({headers: {Authorization: "Bearer " + who}})
const any = status => status > 0
const profile = "/store/customers/me"
const addressBook = profile + "/addresses"
const tag = randomUUID().slice(0, 8)

const placed = {}
const book = []

async function readOrder(id) {
  const {data: {order}} = await api.get(
    "/admin/orders/" + id + "?fields=+shipping_address,+billing_address", adminHeaders)
  assert.ok(order?.id, "the placed order disappeared from the admin read")
  return order
}

async function readBook() {
  return (await api.get(profile, session(owner))).data.customer.addresses ?? []
}

describe("native Store address book against a placed order", () => {
  before(async () => {
    const catalog = await seedCatalog({api, admin, tag})
    const {data: {customer}} = await api.get(profile, session(owner))
    Object.assign(placed, await seedOrder({api, admin, adminHeaders, catalog,
      email: customer.email, token: owner}))
    assert.equal(placed.order.id, placed.cart.id, "native no longer keys the order on the cart id")
    assert.ok(await readOrder(placed.order.id), "the placed order is not readable")
  })

  after(async () => {
    for (const id of book.splice(0).reverse()) {
      await api.delete(addressBook + "/" + id,
        {...session(owner), validateStatus: status => status === 200 || status === 404})
    }
  })

  it("snapshots the quoted address onto the order", async () => {
    const order = await readOrder(placed.order.id)
    assert.ok(order.shipping_address?.id, "the order carries no shipping address")
    assert.ok(order.billing_address?.id, "the order carries no billing address")
    // shop.checkout takes street, city and postal from the cart address and the country and
    // province from the delivery destination (native/sql/30_checkout.sql:118-120).
    assert.equal(order.shipping_address.address_1, address.address_1)
    assert.equal(order.shipping_address.city, address.city)
    assert.equal(order.shipping_address.postal_code, address.postal_code)
    assert.notEqual(order.shipping_address.id, order.billing_address.id)
  })

  it("keeps a placed order unchanged while the same address is edited in the book", async () => {
    const before = await readOrder(placed.order.id)
    assert.ok(before.shipping_address && before.billing_address)

    // Save the order's own street into the book, so a copy that became a reference would be
    // reachable from here, then rewrite and finally remove it.
    const saved = (await api.post(addressBook, {
      first_name: address.first_name, last_name: address.last_name,
      address_1: before.shipping_address.address_1, address_2: "",
      city: before.shipping_address.city, province: before.shipping_address.province,
      postal_code: before.shipping_address.postal_code, country_code: before.shipping_address.country_code,
      phone: before.shipping_address.phone ?? "",
    }, session(owner))).data.customer
    const [entry] = saved.addresses.filter(row => row.address_1 === before.shipping_address.address_1)
    assert.ok(entry?.id, "the address book did not accept the order's own street")
    book.push(entry.id)
    assert.notEqual(entry.id, before.shipping_address.id,
      "the order and the address book share one row")

    const renamed = (await api.post(addressBook + "/" + entry.id, {
      address_1: "9 Rewritten Avenue", city: "Rewritten City", postal_code: "00000",
    }, session(owner))).data.customer
    assert.ok(renamed.addresses.some(row => row.id === entry.id && row.address_1 === "9 Rewritten Avenue"),
      "the address-book write itself did not land")
    assert.deepEqual(await readOrder(placed.order.id), before,
      "editing the address book rewrote the placed order")

    const removed = await api.delete(addressBook + "/" + entry.id,
      {...session(owner), validateStatus: status => status === 200 || status === 404})
    assert.equal(removed.status, 200)
    assert.ok(!(await readBook()).some(row => row.id === entry.id))
    assert.deepEqual(await readOrder(placed.order.id), before,
      "deleting the address book entry rewrote the placed order")
  })

  it("keeps a second order's snapshot independent of the first", async () => {
    const first = await readOrder(placed.order.id)
    const catalog = await seedCatalog({api, admin, tag: tag + "b"})
    const {data: {customer}} = await api.get(profile, session(owner))
    const second = await seedOrder({api, admin, adminHeaders, catalog,
      email: customer.email, token: owner})
    const other = await readOrder(second.order.id)
    assert.notEqual(other.id, first.id)
    assert.notEqual(other.shipping_address.id, first.shipping_address.id,
      "two orders share one order_address row, so one edit would move both")
    assert.deepEqual(first.shipping_address, (await readOrder(placed.order.id)).shipping_address)
  })
})
