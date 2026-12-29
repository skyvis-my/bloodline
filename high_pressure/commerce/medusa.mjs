// External load client. Neither server imports this file.
import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'

const { key, region } = JSON.parse(readFileSync(process.env.FIXTURE))
const guest = {
  email: 'guest@example.test',
  shipping_address: { first_name: 'Alex', last_name: 'Lee', address_1: '1 Main St',
    city: 'Boston', province: 'MA', postal_code: '02108', country_code: 'us' }
}

async function shop(medusa) {
  const base = medusa ? 'http://127.0.0.1:18529/store' : process.argv[2] + '/store'
  const market = !medusa && process.env.BLOOD_STORE_PROFILE === 'market'
  const auth = medusa ? { 'x-publishable-api-key': key } : { Authorization: market ? 'Bearer alice' : 'Bearer demo' }
  const ms = {}
  async function request(step, path, payload, headers = {}) {
    const method = payload === undefined ? 'GET' : 'POST'
    const start = performance.now()
    const response = await fetch(base + path, {
      method, headers: { ...auth, ...(market && method === 'POST' ? { 'Idempotency-Key': randomUUID() } : {}), ...headers, ...(payload ? { 'Content-Type': 'application/json' } : {}) },
      body: payload ? JSON.stringify(payload) : undefined, signal: AbortSignal.timeout(15000)
    })
    const json = await response.json()
    ms[step] = performance.now() - start
    if (!response.ok) throw Error(`${method} ${path} ${response.status}: ${JSON.stringify(json).slice(0,400)}`)
    return json
  }
  const start = performance.now()
  const { products } = await request('catalog', medusa ? '/products?region_id=' + region : '/products')
  assert.equal(products.length, 2)
  const tea = products.find(product => product.title === 'Tea')
  const { cart } = await request('create', '/carts', medusa ? { region_id: region } : null)
  const path = '/carts/' + cart.id
  await request('add', path + '/line-items', medusa
    ? { variant_id: tea.variants[0].id, quantity: 1 } : { product_id: tea.id, quantity: 1 })
  if (market) {
    await request('guest', path, { email: guest.email, shipping_address: {
      ...guest.shipping_address, country: 'us', address: '1 Main St, Boston MA 02108'
    } })
    const { shipping_options } = await request('options', '/shipping-options')
    assert.equal(shipping_options.length, 1)
    const { cart: priced } = await request('shipping', path + '/shipping-methods', { option_id: shipping_options[0].id })
    const { payment_collection } = await request('collection', '/payment-collections', { cart_id: cart.id })
    assert.equal(payment_collection.amount, 1200)
    const { payment_session } = await request('payment', '/payment-collections/' + payment_collection.id + '/payment-sessions',
      { provider_id: 'offline', offline: true })
    assert.equal(payment_session.status, 'pending')
    const result = await request('complete', path + '/complete', null, {
      'Idempotency-Key': randomUUID(), 'If-Match': '"' + priced.version + '"'
    })
    assert.equal(result.decision, 'applied')
    const { order } = await request('retrieve', '/orders/' + cart.id)
    ms.flow = performance.now() - start
    assert.equal(order.id, cart.id)
    assert.equal(order.currency, 'usd')
    assert.equal(order.quote.total, 1200)
    assert.equal(order.payment, 'pending')
    assert.equal(order.items.length, 1)
    assert.equal(order.items[0].quantity, 1)
    assert.equal(order.items[0].product_id, tea.id)
    return ms
  }
  await request('guest', path, guest)
  const { shipping_options } = await request('options', '/shipping-options' + (medusa ? '?cart_id=' + cart.id : ''))
  assert.equal(shipping_options.length, 1)
  await request('shipping', path + '/shipping-methods', { option_id: shipping_options[0].id })
  let headers = {}
  if (medusa) {
    const { payment_collection } = await request('collection', '/payment-collections', { cart_id: cart.id })
    await request('payment', '/payment-collections/' + payment_collection.id + '/payment-sessions',
      { provider_id: 'pp_system_default' })
  } else {
    const { cart: ready } = await request('payment', path + '/payment-sessions', { provider_id: 'offline' })
    assert.equal(ready.payment_ready, true)
    headers = { 'Idempotency-Key': randomUUID(), 'If-Match': '"' + ready.version + '"' }
  }
  const result = await request('complete', path + '/complete', medusa ? {} : null, headers)
  if (medusa) assert.equal(result.type, 'order', JSON.stringify(result.error))
  else assert.equal(result.decision, 'applied')
  const id = medusa ? result.order.id : cart.id
  const { order } = await request('retrieve', '/orders/' + id)
  ms.flow = performance.now() - start
  assert.equal(order.id, id)
  assert.equal(order.currency_code, 'usd')
  assert.equal(order.total, medusa ? 12 : 1200)
  assert.equal(order.items.length, 1)
  assert.equal(order.items[0].quantity, 1)
  assert.equal(order.email, guest.email)
  return ms
}

const warmups = 3
const pairs = 30
const runs = { blood: [], medusa: [] }
for (let i = -warmups; i < pairs; i++) {
  for (const arm of i % 2 ? ['blood', 'medusa'] : ['medusa', 'blood']) {
    const sample = await shop(arm === 'medusa')
    if (i >= 0) runs[arm].push(sample)
  }
}
function summarize(samples) {
  return Object.fromEntries(Object.keys(samples[0]).map(step => {
    const times = samples.map(row => row[step]).sort((a,b) => a-b)
    const rank = p => +times[Math.ceil(p * times.length) - 1].toFixed(3)
    return [step, { p50: rank(.5), p95: rank(.95) }]
  }))
}
console.log(JSON.stringify({ node: process.version, warmups, pairs, unit: 'ms',
  blood: summarize(runs.blood), medusa: summarize(runs.medusa) }, null, 2))
