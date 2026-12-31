// Shared setup for the Store payment suites in this directory.
//
// The reference fixture ../../payments/payment-fixture.mjs publishes its cart line with the Medusa
// product body (title, sales_channels, options, variants[].prices). The native server implements
// POST /admin/products as shop.publish, which accepts exactly {id,title,unit_price,stock} and
// refuses any other key (native/sql/11_publish.sql:16-24), so that body never lands here and every
// suite died in setup before its first assertion. This module keeps setup on the shapes and seeded
// rows the native build serves, and on provider bodies the session whitelist accepts
// (native/sql/23_sessions.sql:116-131) - no provider adapter, no direct SQL, no payment call leaving
// the process.
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"

const [{api, adminHeaders}] = directories()
const storeHeaders = {headers: {Authorization: "Bearer alice"}}

// reg_us ships linked to pp_system_default (native/sql/63_regions.sql:1-16) and is the only region
// the storefront listing reads (native/sql/63_regions.sql:114-116), so it is the enabled region here.
const REGION = "reg_us"
const providerId = "pp_system_default"
const unitPrice = 150
const amount = unitPrice + Math.round(unitPrice * 0.05) + 300 // US tax and delivery
// The destination-bearing quote a session patch needs: shop.session_update compares the stored
// collection against cart.metadata.quote and answers 412 when it is absent
// (native/sql/70_session_update.sql:45-49).
const QUOTE = {email: "alice@example.test", country: "us", address: "1 Main St", coupon: ""}

const collectionPath = "/store/payment-collections"
const sessionsPath = id => `${collectionPath}/${id}/payment-sessions`

// A shop.reject status leaves the server through problem() as {error, message}, and message is fixed
// per status (admin/server.blood:303-311,313-323) - 412 has no arm, so it falls through to the
// default. The native body never carries the upstream detail string, so a suite that compares text
// compares this.
export const refusalMessage = status => ({
  400: "Invalid request", 403: "Access denied", 404: "Resource not found",
  409: "Request conflicts with current state", 412: "Request failed",
}[status] ?? "Request failed")

export async function nativePayments() {
  // Each suite file is its own process over one database, and a repeated external id is refused
  // (native/sql/11_publish.sql:40-45), so every run publishes its own line. shop.publish mints the
  // variant as variant_<pid(external_id)> and pid is the bare external id for the demo tenant
  // (native/sql/11_publish.sql:31-33, native/sql/00_core.sql:6-7); the product projection carries
  // no variants array (native/sql/10_catalog.sql:45-50), so the id is derived, not read back.
  const externalId = `payshirt${process.pid}`
  const variantId = `variant_${externalId}`
  const {product} = (await api.post("/admin/products",
    {id: externalId, title: "Payment shirt", unit_price: unitPrice, stock: 100}, adminHeaders)).data
  assert.equal(product?.id, externalId)

  const regionWithProvider = {id: REGION, currency_code: "usd"}
  // A region carrying no provider is created per run: the bare name is only unique per process, and
  // the refusal it proves needs no quote (selection is refused on enablement, not staleness).
  const {region: withoutProvider} = (await api.post("/admin/regions",
    {name: `No provider ${process.pid}`, currency_code: "usd", payment_providers: []}, adminHeaders)).data
  assert.ok(withoutProvider?.id)
  const regionWithoutProvider = {...withoutProvider, currency_code: "usd"}

  async function createCart(region_id = REGION, {quote = true} = {}) {
    const {cart} = (await api.post("/store/carts",
      {region_id, items: [{variant_id: variantId, quantity: 1}]}, storeHeaders)).data
    assert.ok(cart?.id, "the published line must be quotable")
    if (!quote) return cart
    const {cart: quoted} = (await api.post(`/store/carts/${cart.id}/quote`, QUOTE, storeHeaders)).data
    assert.equal(quoted.quote.total, amount)
    assert.equal(quoted.quote.currency, "usd")
    return quoted
  }

  async function createPaymentCollection(region_id = REGION, options = {}) {
    const cart = await createCart(region_id, options)
    const {payment_collection: paymentCollection} =
      (await api.post(collectionPath, {cart_id: cart.id}, storeHeaders)).data
    assert.ok(paymentCollection?.id)
    return {cart, paymentCollection}
  }

  const selectSession = (payment_collection_id, body = {provider_id: providerId}) =>
    api.post(sessionsPath(payment_collection_id), body, storeHeaders)

  async function createPaymentSession(provider = providerId, region_id = REGION) {
    const {cart, paymentCollection} = await createPaymentCollection(region_id)
    const {data} = await selectSession(paymentCollection.id, {provider_id: provider})
    return {cart, paymentCollection, paymentSession: data.payment_collection.payment_sessions[0]}
  }

  const patchSession = (payment_collection_id, payment_session_id, client_data) =>
    api.post(`${sessionsPath(payment_collection_id)}/${payment_session_id}`, {client_data}, storeHeaders)

  const readPayment = async id =>
    (await api.get(`/admin/payments/${id}`, adminHeaders)).data.payment_session

  return {quoteDetails: QUOTE, name: "native", api, adminHeaders, storeHeaders, providerId, amount, product: {...product, variants: [{id:variantId}]},
    variants: [{id: variantId, sku: externalId}], variantId, externalId, region: regionWithProvider,
    regionWithProvider, regionWithoutProvider, salesChannel: {id: "retail"}, collectionPath, sessionsPath,
    createCart, createPaymentCollection, createPaymentSession, selectSession, patchSession, readPayment}
}
