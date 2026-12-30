import assert from "node:assert/strict"
import { describe, it } from "node:test"
import { cases as cartFields } from "../cart/cart-fields.mjs"
import { cases as cartMetadata } from "../cart/cart-metadata.mjs"
import { directories } from "../currency/currency-fixture.mjs"

const [{api}] = directories()
const storeHeaders = {headers: {Authorization: "Bearer alice"}}
const bob = {headers: {Authorization: "Bearer bob"}}
const createCart = async () =>
  (await api.post("/store/carts", {region_id: "reg_us"}, storeHeaders)).data.cart
const cartPath = cart => `/store/carts/${cart.id}`
const linePath = cart => `${cartPath(cart)}/line-items`
const {data: {variants}} = await api.get("/store/products/tea/variants", storeHeaders)
assert.ok(variants[0]?.id)
const product = {variants}
const tea = {variant_id: variants[0].id, quantity: 1}
const addTea = async cart => (await api.post(linePath(cart), tea, storeHeaders)).data.cart

const regionalCart = await createCart()
describe("native Store cart fields", () => {
  cartFields({api, cart: regionalCart, storeHeaders})
})

const personalizedCart = await addTea(await createCart())
describe("native Store personalized lines", () => {
  cartMetadata({api, cart: personalizedCart, product, storeHeaders})
})

describe("native Store cart ownership", () => {
  it("checks the shopper and cart before deleting a line", async () => {
    const original = await addTea(await createCart())
    const second = await addTea(await createCart())
    const [item] = original.items
    const line = `${linePath(original)}/${item.id}`
    assert.notEqual(item.id, second.items[0].id)
    await assert.rejects(api.get(cartPath(original), bob), error => error.response?.status === 404)
    await assert.rejects(api.delete(line, bob), error => error.response?.status === 404)
    await assert.rejects(api.delete(`${linePath(second)}/${item.id}`, storeHeaders),
      error => error.response?.status === 404 &&
        error.response.data.message === `Line item with id: ${item.id} was not found`)
    assert.deepEqual((await api.get(cartPath(original), storeHeaders)).data.cart, original)
    assert.deepEqual((await api.get(cartPath(second), storeHeaders)).data.cart, second)

    const response = await api.delete(line, storeHeaders)
    assert.equal(response.status, 200)
    const remaining = (await api.get(cartPath(original), storeHeaders)).data.cart
    assert.deepEqual(remaining.items, [])
    assert.equal(remaining.total, 0)
  })
})

it("retires the prior collection when a promotion changes a pending system payment", async () => {
  const cart = await addTea(await createCart())
  const collect = async () => (await api.post("/store/payment-collections",
    {cart_id:cart.id}, storeHeaders)).data.payment_collection
  const select = (id, headers) => api.post("/store/payment-collections/" + id + "/payment-sessions",
    {provider_id:"pp_system_default"}, headers)
  const before = await collect()
  await select(before.id, storeHeaders)
  const {data:{cart:changed}} = await api.post(cartPath(cart) + "/promotions",
    {promo_codes:["SAVE10"]}, storeHeaders)
  assert.ok(changed.total < before.amount)
  const current = await collect()
  assert.notEqual(current.id, before.id)
  assert.equal(changed.payment_collection.id, current.id)
  assert.equal(current.amount, changed.total)
  assert.deepEqual(current.sessions, [])
  await assert.rejects(select(before.id, storeHeaders), error => error.response?.status === 412)
  await assert.rejects(select(current.id, bob), error => error.response?.status === 404)
  assert.equal((await select(current.id, storeHeaders)).data.payment_session.amount, changed.total)
})
